# pc_table

Eight 32-bit PCs, with combinational read for the issuing warp. At an edge, W's r15 write outranks X3's taken branch, which outranks D's PC+4. Hold suppresses the next fetch; release restores it even when a conditional r15 write fails. Tested with `tb/fetch`; the full lane routed path from instruction memory to this control is currently too slow for 4 ns.
