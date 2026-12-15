import cocotb
from cocotb.triggers import Timer


@cocotb.test()
async def assembled_vfp_subset(dut):
    # Words assembled with Vitis arm-none-eabi-gcc from gate0/fp_encoding_probe.S.
    cases = [
        (0xEEA70A27, "fma", 0, 14, 15, 0, 0),
        (0xEEE10A21, "fma", 1, 2, 3, 0, 0),
        (0xEEEFFA2E, "fma", 31, 30, 29, 0, 0),
        (0xED9F0A05, "load", 0, 0, 0, 20, 0),
        (0xEDD40A03, "load", 1, 0, 0, 12, 0),
        (0xED45FA04, "store", 31, 0, 0, -16, 0),
        (0xECB07A01, "load", 14, 0, 0, 0, 1),
        (0xECF3FA01, "load", 31, 0, 0, 0, 1),
        (0xECE07A01, "store", 15, 0, 0, 0, 1),
        (0xECA7FA01, "store", 30, 0, 0, 0, 1),
    ]
    for word, kind, sd, sn, sm, offset, writeback in cases:
        dut.ins.value = word
        await Timer(1, unit="ns")
        assert int(dut.accept.value) == 1
        assert int(getattr(dut, "is_" + kind).value) == 1
        assert int(dut.sd.value) == sd
        if kind == "fma":
            assert int(dut.sn.value) == sn
            assert int(dut.sm.value) == sm
        else:
            assert int(dut.mem_offset.value) == offset & 0xFFFFFFFF
            assert int(dut.base_writeback.value) == writeback

    for word in (0xE12FFF1E, 0xFEE10A21, 0xED9F0B05, 0xECB07A02, 0xFFFFFFFF):
        dut.ins.value = word
        await Timer(1, unit="ns")
        assert int(dut.accept.value) == 0
