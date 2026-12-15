"""Serve a local prompt console backed by the ZC702 Qwen runner."""

import argparse
from functools import partial
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import threading
import time
import zlib

import gguf
from tokenizers import Tokenizer


ROOT = Path(__file__).resolve().parents[2]
CONTEXT = 32
WIDTH = 896
PREFIX = 8 + CONTEXT * WIDTH * 4
TOKEN_COUNT = re.compile(
    r"\b(?:exactly|at most|only|just|generate|return)\s+"
    r"(10|[1-9])\s+(?:output\s+)?tokens?\b", re.IGNORECASE,
)


def chat_tokens(tokenizer, prompt):
    # A single Qwen user turn followed by the assistant generation marker.
    text = f"<|im_start|>user\n{prompt.strip()}<|im_end|>\n<|im_start|>assistant\n"
    return tokenizer.encode(text, add_special_tokens=False).ids


def answer_text(tokenizer, generated, stop_at_newline):
    answer = tokenizer.decode(generated)
    if stop_at_newline:
        answer, separator, _ = answer.lstrip("\r\n").partition("\n")
        return answer.rstrip("\r"), bool(separator)
    return answer, False


def file_crc(path):
    crc = 0
    with path.open("rb") as data:
        while chunk := data.read(1024 * 1024):
            crc = zlib.crc32(chunk, crc)
    return f"0x{crc:08x}"


class Board:
    def __init__(self, args):
        self.args = args
        self.tokenizer = Tokenizer.from_file(str(args.tokenizer))
        self.tensors = {tensor.name: tensor for tensor in gguf.GGUFReader(args.model).tensors}
        model_info = args.model.stat()
        self.payload = args.work / f"prompt-{model_info.st_ino}-{model_info.st_mtime_ns}.bin"
        self.layers_crc = file_crc(args.layers)
        self.warm = args.reuse_ddr
        self.lock = threading.Lock()
        self.state = {"phase": "idle"}

    def start(self, prompt):
        ids = chat_tokens(self.tokenizer, prompt)
        if not 1 <= len(ids) <= CONTEXT:
            raise ValueError(f"This prompt uses {len(ids)} tokens with chat formatting. Shorten it to fit {CONTEXT}.")
        limit = TOKEN_COUNT.search(prompt)
        requested_tokens = int(limit[1]) if limit else None
        stop_at_newline = bool(re.search(r"\b(?:newline|line break|one line|single line)\b", prompt, re.IGNORECASE))
        with self.lock:
            if self.state["phase"] == "running":
                raise ValueError("A board run is already in progress.")
            self.state = {
                "phase": "running", "detail": "Preparing prompt embeddings", "tokens": len(ids),
                "started": time.monotonic(), "prompt": prompt,
            }
        threading.Thread(target=self.run, args=(ids, requested_tokens, stop_at_newline), daemon=True).start()

    def update(self, **fields):
        with self.lock:
            self.state.update(fields)

    def snapshot(self):
        with self.lock:
            snapshot = dict(self.state)
        started = snapshot.pop("started", None)
        if started is not None and "elapsed" not in snapshot:
            snapshot["elapsed"] = time.monotonic() - started
        return snapshot

    def run(self, ids, requested_tokens, stop_at_newline):
        hit_breakpoint = False
        bad_ddr = False
        try:
            embedding = self.tensors["token_embd.weight"]
            prefix = bytearray(struct.pack("<II", 0x51575032, len(ids)))
            for token in ids:
                row = gguf.dequantize(embedding.data[token], embedding.tensor_type)
                prefix.extend(row.astype("<f4").tobytes())
            prefix.extend(bytes(PREFIX - len(prefix)))
            if self.payload.exists():
                with self.payload.open("r+b") as output:
                    output.write(prefix)
            else:
                vocab = self.tensors["output.weight"]
                if tuple(vocab.shape) != (WIDTH, 151936) or vocab.tensor_type != gguf.GGMLQuantizationType.Q8_0:
                    raise ValueError("Expected the Qwen2.5-0.5B Q8_0 vocabulary matrix.")
                with self.payload.with_suffix(".tmp").open("wb") as output:
                    output.write(prefix)
                    vocab.data.reshape(151936, WIDTH // 32, 34).transpose(1, 0, 2).tofile(output)
                self.payload.with_suffix(".tmp").replace(self.payload)

            env = dict(os.environ, LILGPU_BOARD_APP=str(self.args.elf),
                       QWEN_LAYERS=str(self.args.layers), QWEN_PROMPT=str(self.payload),
                       QWEN_LAYERS_CRC=self.layers_crc, QWEN_PROMPT_CRC=file_crc(self.payload),
                       QWEN_OUTPUT=str(self.args.work / "browser_logits.f32"),
                       QWEN_GENERATE="1",
                       QWEN_REUSE_DDR="1" if self.warm else "0")
            self.update(detail="Connecting to the ZC702")
            with (self.args.work / "browser_xsdb.log").open("w") as log:
                result = None
                generated = []
                first_elapsed = None
                answer = ""
                stop_reason = None
                with subprocess.Popen(
                    ["xsdb", str(ROOT / "board/run_qwen_prompt.tcl")], cwd=ROOT, env=env,
                    stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                ) as process:
                    for line in process.stdout:
                        log.write(line)
                        log.flush()
                        match = re.search(r"Qwen greedy token (\d+), integer dot mismatches 0", line)
                        new_token = re.fullmatch(r"Qwen generated token (\d+)", line.strip())
                        request = re.fullmatch(r"Qwen needs embedding (\d+)", line.strip())
                        if match:
                            result = int(match[1])
                        elif new_token:
                            generated.append(int(new_token[1]))
                            if first_elapsed is None:
                                first_elapsed = time.monotonic() - self.state["started"]
                            answer, line_complete = answer_text(self.tokenizer, generated, stop_at_newline)
                            if line_complete:
                                stop_reason = "requested newline"
                            elif requested_tokens is not None and len(generated) >= requested_tokens:
                                stop_reason = "requested token count"
                            self.update(answer=answer, output_tokens=len(generated),
                                        first_elapsed=first_elapsed, token=generated[0])
                        elif request:
                            if stop_reason:
                                process.stdin.write("STOP\n")
                            else:
                                token = int(request[1])
                                row = gguf.dequantize(embedding.data[token], embedding.tensor_type)
                                data = row.astype("<f4").tobytes()
                                path = self.args.work / "decode_embedding.bin"
                                path.write_bytes(data)
                                process.stdin.write(f"{path}\n0x{zlib.crc32(data):08x}\n")
                            process.stdin.flush()
                        elif line.startswith("Staging "):
                            self.update(detail=f"Uploading {Path(line.split()[1]).name} to DDR over JTAG")
                        elif line.startswith("Prompt tokens "):
                            self.update(detail=line.strip())
                        elif line.startswith("A9 core 0 is paused at a breakpoint."):
                            hit_breakpoint = True
                        elif line.startswith("DDR integrity check failed"):
                            bad_ddr = True
                        elif line.startswith("Checking packed model data"):
                            self.update(detail=line.strip())
                    status = process.wait()
            if status or result is None:
                if bad_ddr:
                    raise RuntimeError("The board detected damaged weights in DDR. Press Run to reload them over JTAG.")
                if hit_breakpoint:
                    raise RuntimeError(
                        "Vitis paused the A9 at a breakpoint. Stop the Vitis debug session, "
                        "leave the board powered on, and press Run again to reuse the uploaded weights."
                    )
                raise RuntimeError(f"Board run failed. See {self.args.work / 'browser_xsdb.log'}.")
            self.warm = True
            elapsed = time.monotonic() - self.state["started"]
            self.update(phase="done", answer=answer, output_tokens=len(generated),
                        elapsed=elapsed, stop_reason=stop_reason)
        except (OSError, ValueError, RuntimeError) as exc:
            self.warm = hit_breakpoint
            self.update(phase="error", detail=str(exc), elapsed=time.monotonic() - self.state["started"])


class Handler(BaseHTTPRequestHandler):
    def __init__(self, *args, board, origin, **kwargs):
        self.board = board
        self.origin = origin
        super().__init__(*args, **kwargs)

    def reply(self, code, data, content_type="application/json"):
        body = json.dumps(data).encode() if content_type == "application/json" else data
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/":
            self.reply(200, Path(__file__).with_name("prompt_ui.html").read_bytes(), "text/html; charset=utf-8")
        elif self.path == "/status":
            self.reply(200, self.board.snapshot())
        else:
            self.reply(404, {"error": "Page not found."})

    def do_POST(self):
        if self.path != "/prompt" or self.headers.get("Origin") != self.origin:
            self.reply(403, {"error": "Submit the prompt from the local interface."})
            return
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 8192:
                raise ValueError("Prompt request is too large or empty.")
            data = json.loads(self.rfile.read(size))
            prompt = data.get("prompt") if isinstance(data, dict) else None
            if not isinstance(prompt, str) or not prompt.strip():
                raise ValueError("Enter a prompt first.")
            self.board.start(prompt)
        except ValueError as exc:
            self.reply(400, {"error": str(exc)})
            return
        self.reply(202, self.board.snapshot())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("tokenizer", "model", "layers", "elf", "work"):
        parser.add_argument(f"--{name}", required=True, type=lambda path: Path(path).resolve())
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--reuse-ddr", action="store_true", help="Keep an already programmed board warm")
    args = parser.parse_args()
    args.work.mkdir(parents=True, exist_ok=True)
    origin = f"http://127.0.0.1:{args.port}"
    server = ThreadingHTTPServer(("127.0.0.1", args.port), partial(Handler, board=Board(args), origin=origin))
    print(origin, flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
