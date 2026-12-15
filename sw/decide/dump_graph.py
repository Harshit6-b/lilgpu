import onnx, sys
from onnx import numpy_helper
m = onnx.load_from_string(open(sys.argv[1], "rb").read())
g = m.graph
consts = {}
for n in g.node:
    if n.op_type == "Constant":
        for a in n.attribute:
            if a.name == "value":
                v = numpy_helper.to_array(a.t)
                consts[n.output[0]] = v
inits = {t.name: tuple(t.dims) for t in g.initializer}
def show(x):
    if x in inits: return f"W{inits[x]}:{x[-28:]}"
    if x in consts:
        v = consts[x]; return f"c{v.tolist() if v.size<=4 else v.shape}"
    return x[-30:]
skip = {"Constant"}
for i, n in enumerate(g.node):
    if n.op_type in skip: continue
    attrs = {a.name: onnx.helper.get_attribute_value(a) for a in n.attribute if a.name not in ("nodes_treeids","nodes_nodeids","nodes_featureids","nodes_values","nodes_modes","nodes_truenodeids","nodes_falsenodeids","target_treeids","target_nodeids","target_ids","target_weights")}
    print(i, n.op_type, [show(x) for x in n.input], "->", [o[-30:] for o in n.output], attrs if attrs else "")
