"""strip_onnx.py SOURCE DEST : copies an ONNX file without the exporter's debug notes (stack traces with folder paths of the
computer that exported it). Works on the protobuf bytes directly, so weights and graph are copied as they are."""
import sys

# message -> (fields to drop, fields that hold another message)
RULES = {
    "Model": ({6}, {7: "Graph", 25: "Function"}),
    "Graph": ({10, 16}, {1: "Node", 5: "Tensor", 11: "Value", 12: "Value", 13: "Value"}),
    "Node": ({6, 9}, {5: "Attribute"}),
    "Attribute": ({13}, {5: "Tensor", 6: "Graph", 10: "Tensor", 11: "Graph"}),
    "Function": ({8, 14}, {7: "Node", 11: "Attribute", 12: "Value"}),
    "Value": ({3, 4}, {}),
    "Tensor": ({12, 16}, {}),
}


def varint(b, i):
    n = s = 0
    while True:
        c = b[i]; i += 1; n |= (c & 127) << s; s += 7
        if c < 128:
            return n, i


def encode(n):
    out = bytearray()
    while n > 127:
        out.append(n & 127 | 128); n >>= 7
    out.append(n)
    return bytes(out)


def strip(b, kind):
    drop, nested = RULES[kind]; out = []; i = 0
    while i < len(b):
        start = i; key, i = varint(b, i); field, wire = key >> 3, key & 7
        if wire == 0:
            _, i = varint(b, i)
        elif wire == 1:
            i += 8
        elif wire == 5:
            i += 4
        elif wire == 2:
            n, i = varint(b, i); body = b[i:i + n]; i += n
            if field in nested and field not in drop:
                new = strip(body, nested[field]); out += [encode(key), encode(len(new)), new]; continue
        else:
            raise SystemExit(f"unexpected wire type {wire}")
        if i > len(b):
            raise SystemExit("truncated file")
        if field not in drop:
            out.append(b[start:i])
    return b"".join(out)


with open(sys.argv[1], "rb") as f:
    data = strip(memoryview(f.read()), "Model")
if b"/Users/" in data:
    raise SystemExit("a folder path is left in " + sys.argv[2])
with open(sys.argv[2], "wb") as f:
    f.write(data)
