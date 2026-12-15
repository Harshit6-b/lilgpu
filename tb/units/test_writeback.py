import cocotb
from cocotb.triggers import Timer


@cocotb.test()
async def conditional_pc_release_and_selection(dut):
    for name in ("valid", "kind", "wa", "we", "writes_pc", "pass",
                 "alu_result", "alu_we", "alu_fwe", "alu_nzcv",
                 "load_value", "mul_result", "branch_link", "branch_link_we"):
        getattr(dut, name).value = 0
    dut.valid.value, dut.kind.value = 1, 2  # load
    dut.wa.value, dut.we.value, dut.writes_pc.value = 15, 1, 1
    dut.load_value.value = 0x12345678
    await Timer(1, unit="ns")
    assert int(dut.pc_release.value) == 1
    assert int(dut.pc_we.value) == 0
    assert int(dut.reg_we.value) == 0
    getattr(dut, "pass").value = 1
    await Timer(1, unit="ns")
    assert int(dut.pc_we.value) == 1
    assert int(dut.pc_value.value) == 0x12345678
    assert int(dut.reg_we.value) == 0
    dut.wa.value, dut.writes_pc.value = 2, 0
    await Timer(1, unit="ns")
    assert int(dut.reg_we.value) == 1
    assert int(dut.wd.value) == 0x12345678
    dut.valid.value = 0
    await Timer(1, unit="ns")
    assert int(dut.reg_we.value) == 0
    assert int(dut.pc_release.value) == 0
