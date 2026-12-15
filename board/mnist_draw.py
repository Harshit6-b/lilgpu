"""Draw a digit and ask the connected LiLGPU board to classify it over UART."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import math
import struct
import subprocess
import time
import tkinter as tk
from tkinter import filedialog, messagebox

from PIL import Image, ImageDraw, ImageFont, ImageOps
import serial


BG, PANEL, INK, MUTED, ACCENT = "#0b1522", "#13243a", "#eef6ff", "#9db2c7", "#65e3be"
SIZE = 280


def board_compute_text(ticks, timer_hz):
    nanoseconds = (ticks * 1_000_000_000 + timer_hz // 2) // timer_hz
    return f"Board compute  {nanoseconds:,} ns"


def result_image(ink, result):
    digit, board_ticks, _, timer_hz, logits, uart_ms = result
    image = Image.new("RGB", (760, 460), BG)
    draw = ImageDraw.Draw(image)

    def text(x, y, value, size=18, color=INK):
        try:
            font = ImageFont.truetype("DejaVuSans.ttf", size)
        except OSError:
            font = ImageFont.load_default()
        draw.text((x, y), value, font=font, fill=color)

    text(24, 16, "LiLGPU Digit Lab", 30)
    text(24, 55, "ZC702  /  Live MNIST inference", 16, MUTED)
    draw.rounded_rectangle((24, 90, 324, 390), radius=8, fill=PANEL)
    image.paste(ImageOps.colorize(ink, "#050a13", INK), (34, 100))
    draw.rounded_rectangle((340, 90, 736, 390), radius=8, fill=PANEL)
    text(356, 103, f"Prediction  {digit}", 26, ACCENT)
    low, high = min(logits), max(logits)
    for i, value in enumerate(logits):
        y = 147 + i * 21
        text(358, y - 3, str(i), 14)
        draw.rectangle((384, y, 650, y + 10), fill="#223950")
        width = int(266 * (value - low) / (high - low)) if high > low else 133
        if width:
            draw.rectangle((384, y, 384 + width, y + 10), fill=ACCENT if i == digit else "#427da6")
        text(664, y - 3, f"{value:.2f}", 14, MUTED)
    text(358, 360, "Bars show relative logits", 14, MUTED)
    text(24, 399, board_compute_text(board_ticks, timer_hz), 22, ACCENT)
    text(24, 430, f"{board_ticks:,} ticks at {timer_hz / 1e6:.3f} MHz   |   UART round trip {uart_ms:.1f} ms", 14, MUTED)
    return image


def encode_digit(image):
    box = image.getbbox()
    if not box:
        return None
    ink = image.crop(box)
    # Leave room around thick pen strokes in the 28x28 MNIST frame.
    scale = 19 / max(ink.size)
    ink = ink.resize(tuple(max(1, round(n * scale)) for n in ink.size), Image.Resampling.LANCZOS)
    sample = Image.new("L", (28, 28))
    sample.paste(ink, ((28 - ink.width) // 2, (28 - ink.height) // 2))
    pixels = sample.tobytes()
    mass = sum(pixels)
    if not mass:
        return None
    center_x = sum((i % 28) * value for i, value in enumerate(pixels)) / mass
    center_y = sum((i // 28) * value for i, value in enumerate(pixels)) / mass
    sample = sample.transform((28, 28), Image.Transform.AFFINE,
                              (1, 0, center_x - 13.5, 0, 1, center_y - 13.5),
                              Image.Resampling.BILINEAR)
    return bytes((pixel * 127 + 127) // 255 for pixel in sample.tobytes())


class Board:
    def __init__(self, port):
        self.port = port
        self.serial = None

    def close(self):
        if self.serial:
            self.serial.close()
            self.serial = None

    def classify(self, payload):
        try:
            if self.serial is None:
                try:
                    holder = subprocess.run(["fuser", self.port], capture_output=True, timeout=1)
                except (FileNotFoundError, subprocess.TimeoutExpired):
                    holder = None
                if holder is not None and holder.returncode == 0:
                    raise RuntimeError(f"{self.port} is in use. Close the other Digit Lab window or serial terminal, then draw again.")
                self.serial = serial.Serial(self.port, 115200, timeout=0.4,
                                            write_timeout=1, exclusive=True)
                self.serial.reset_input_buffer()
            start = time.perf_counter()
            self.serial.write(b"LGM1" + payload)
            header = self.serial.read_until(b"LGR3", 2048)
            if not header.endswith(b"LGR3"):
                raise RuntimeError("No timing reply. Check that the updated live firmware is running.")
            raw = self.serial.read(60)
            if len(raw) != 60:
                raise RuntimeError("Incomplete reply from board")
            status, digit, board_ticks, matrix_ticks, timer_hz, *logits = struct.unpack("<IiIII10f", raw)
            if status or not 0 <= digit <= 9 or not timer_hz or not all(map(math.isfinite, logits)):
                raise RuntimeError(f"Invalid inference reply (status {status})")
            return digit, board_ticks, matrix_ticks, timer_hz, logits, (time.perf_counter() - start) * 1000
        except (OSError, RuntimeError):
            self.close()
            raise


class DrawApp:
    def __init__(self, root, board):
        self.root, self.board = root, board
        self.worker = ThreadPoolExecutor(max_workers=1)
        self.ink = Image.new("L", (SIZE, SIZE))
        self.pen = ImageDraw.Draw(self.ink)
        self.prev = None
        self.revision = self.sent = 0
        self.pending = None
        self.saved_result = None
        self.timer_job = None

        root.title("LiLGPU Digit Lab")
        root.configure(bg=BG)
        root.resizable(False, False)
        outer = tk.Frame(root, bg=BG, padx=24, pady=18)
        outer.pack()
        tk.Label(outer, text="LiLGPU Digit Lab", fg=INK, bg=BG, font=("Sans", 22, "bold")).pack(anchor="w")
        tk.Label(outer, text="Draw one digit. The ZC702 runs the classifier.", fg=MUTED, bg=BG,
                 font=("Sans", 11)).pack(anchor="w", pady=(2, 14))
        body = tk.Frame(outer, bg=BG)
        body.pack(fill="x")
        left = tk.Frame(body, bg=PANEL, padx=12, pady=12)
        left.pack(side="left", fill="y", padx=(0, 14))
        self.canvas = tk.Canvas(left, width=SIZE, height=SIZE, bg="#050a13",
                                highlightthickness=1, highlightbackground="#3d5470", cursor="crosshair")
        self.canvas.pack()
        self.canvas.bind("<Button-1>", self.begin)
        self.canvas.bind("<B1-Motion>", self.stroke)
        self.canvas.bind("<ButtonRelease-1>", self.end)
        controls = tk.Frame(left, bg=PANEL)
        controls.pack(fill="x", pady=(10, 0))
        tk.Button(controls, text="Clear drawing", command=self.clear, bg="#294766", fg=INK,
                  activebackground=ACCENT, relief="flat", padx=10, pady=4).pack(side="left")
        self.save_button = tk.Button(controls, text="Save result image", command=self.save_result,
                                     bg="#294766", fg=INK, activebackground=ACCENT,
                                     relief="flat", padx=10, pady=4, state="disabled")
        self.save_button.pack(side="right")
        right = tk.Frame(body, bg=PANEL, padx=14, pady=12)
        right.pack(side="left", fill="y")
        self.prediction = tk.Label(right, text="Prediction  —", fg=ACCENT, bg=PANEL, font=("Sans", 20, "bold"))
        self.prediction.pack(anchor="w")
        self.bars = tk.Canvas(right, width=306, height=242, bg=PANEL, highlightthickness=0)
        self.bars.pack(pady=(4, 0))
        self.draw_bars()
        self.timing = tk.Label(outer, text="Timing appears after the first board response", fg=MUTED, bg=BG)
        self.timing.pack(anchor="w", pady=(12, 0))
        self.board_timing = tk.Label(right, text="Board compute  —", fg=ACCENT, bg=PANEL, font=("Sans", 12, "bold"))
        self.board_timing.pack(anchor="w", pady=(2, 0))
        self.status = tk.Label(outer, text=f"UART  {board.port}  ·  115200 baud", fg=MUTED, bg=BG,
                               anchor="w", wraplength=640, justify="left")
        self.status.pack(anchor="w", pady=(4, 0))
        root.bind("<Escape>", lambda _: self.clear())
        root.protocol("WM_DELETE_WINDOW", self.close)

    def draw_bars(self, logits=None, digit=None):
        self.bars.delete("all")
        if logits is not None:
            low, high = min(logits), max(logits)
        for i in range(10):
            y = 12 + i * 24
            self.bars.create_text(7, y, text=str(i), fill=INK, font=("Monospace", 10))
            self.bars.create_rectangle(23, y - 6, 245, y + 6, fill="#223950", outline="")
            if logits is not None:
                width = 222 * (logits[i] - low) / (high - low) if high > low else 111
                self.bars.create_rectangle(23, y - 6, 23 + width, y + 6,
                                           fill=ACCENT if i == digit else "#427da6", outline="")
                self.bars.create_text(300, y, text=f"{logits[i]:.2f}", fill=MUTED, anchor="e",
                                      font=("Monospace", 9))

    def begin(self, event):
        self.prev = (event.x, event.y)
        self.stroke(event)

    def stroke(self, event):
        pos = (event.x, event.y)
        prev = self.prev or pos
        self.canvas.create_line(*prev, *pos, fill=INK, width=19, capstyle="round")
        self.pen.line((prev, pos), fill=255, width=19)
        x, y = pos
        circle = (x - 9, y - 9, x + 9, y + 9)
        self.canvas.create_oval(*circle, fill=INK, outline="")
        self.pen.ellipse(circle, fill=255)
        self.prev = pos
        self.revision += 1
        self.save_button.configure(state="disabled")
        self.schedule()

    def end(self, _):
        self.prev = None
        self.schedule(1)

    def clear(self):
        self.canvas.delete("all")
        self.pen.rectangle((0, 0, SIZE, SIZE), fill=0)
        self.prev = None
        self.revision += 1
        self.save_button.configure(state="disabled")
        self.prediction.configure(text="Prediction  —")
        self.board_timing.configure(text="Board compute  —")
        self.timing.configure(text="Timing appears after the first board response")
        self.draw_bars()

    def schedule(self, delay=105):
        if self.timer_job is not None:
            self.root.after_cancel(self.timer_job)
        self.timer_job = self.root.after(delay, self.submit)

    def submit(self):
        self.timer_job = None
        if self.pending is not None or self.revision == self.sent:
            return
        data = encode_digit(self.ink)
        self.sent = self.revision
        if data is not None:
            self.pending = self.worker.submit(self.board.classify, data)
            self.root.after(12, self.poll)

    def poll(self):
        if not self.pending.done():
            self.root.after(12, self.poll)
            return
        try:
            result = self.pending.result()
            digit, board_ticks, _, timer_hz, logits, uart_ms = result
            if self.sent == self.revision:
                self.saved_result = result
                self.prediction.configure(text=f"Prediction  {digit}")
                self.draw_bars(logits, digit)
                self.board_timing.configure(text=board_compute_text(board_ticks, timer_hz))
                self.timing.configure(text=f"{board_ticks:,} timer ticks at {timer_hz / 1e6:.3f} MHz"
                                           f"    ·    UART round trip  {uart_ms:.1f} ms")
                self.status.configure(text="Live FPGA result  ·  Bars show relative logits")
                self.save_button.configure(state="normal")
        except (OSError, RuntimeError) as error:
            self.status.configure(text=str(error))
        finally:
            self.pending = None
            if self.sent != self.revision:
                self.schedule(1)

    def save_result(self):
        if self.saved_result is None or self.save_button["state"] == "disabled":
            return
        try:
            image = result_image(self.ink, self.saved_result)
            path = filedialog.asksaveasfilename(parent=self.root, defaultextension=".png",
                                               initialfile=time.strftime("lilgpu-mnist-%Y%m%d-%H%M%S.png"),
                                               filetypes=[("PNG image", "*.png")])
            if path:
                image.save(path, format="PNG")
        except (OSError, tk.TclError) as error:
            messagebox.showerror("Could not save result image", str(error), parent=self.root)

    def close(self):
        self.worker.submit(self.board.close)
        self.worker.shutdown(wait=False)
        self.root.destroy()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", default="/dev/ttyUSB0")
    args = parser.parse_args()
    root = tk.Tk()
    DrawApp(root, Board(args.port))
    root.mainloop()


if __name__ == "__main__":
    main()
