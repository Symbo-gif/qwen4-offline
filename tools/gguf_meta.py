"""Minimal GGUF metadata reader (header only, no tensor data, no third-party deps).

Usage:
  python -I gguf_meta.py <file.gguf>                 # summary of metadata + tensor stats
  python -I gguf_meta.py <file.gguf> --dump-templates <out_dir>
"""
import struct
import sys
import os

T_U8, T_I8, T_U16, T_I16, T_U32, T_I32, T_F32, T_BOOL, T_STR, T_ARR, T_U64, T_I64, T_F64 = range(13)
SCALAR = {T_U8: "<B", T_I8: "<b", T_U16: "<H", T_I16: "<h", T_U32: "<I", T_I32: "<i",
          T_F32: "<f", T_BOOL: "<?", T_U64: "<Q", T_I64: "<q", T_F64: "<d"}
GGML_TYPES = {0: "F32", 1: "F16", 2: "Q4_0", 3: "Q4_1", 6: "Q5_0", 7: "Q5_1", 8: "Q8_0", 9: "Q8_1",
              10: "Q2_K", 11: "Q3_K", 12: "Q4_K", 13: "Q5_K", 14: "Q6_K", 15: "Q8_K", 16: "IQ2_XXS",
              17: "IQ2_XS", 18: "IQ3_XXS", 19: "IQ1_S", 20: "IQ4_NL", 21: "IQ3_S", 22: "IQ2_S",
              23: "IQ4_XS", 24: "I8", 25: "I16", 26: "I32", 27: "I64", 28: "F64", 29: "IQ1_M", 30: "BF16"}


def rd(f, fmt):
    size = struct.calcsize(fmt)
    return struct.unpack(fmt, f.read(size))[0]


def rd_str(f):
    n = rd(f, "<Q")
    return f.read(n).decode("utf-8", errors="replace")


def rd_val(f, t, keep_arrays):
    if t in SCALAR:
        return rd(f, SCALAR[t])
    if t == T_STR:
        return rd_str(f)
    if t == T_ARR:
        et = rd(f, "<I")
        n = rd(f, "<Q")
        if et in SCALAR and not keep_arrays:
            f.seek(struct.calcsize(SCALAR[et]) * n, os.SEEK_CUR)
            return ("array", et, n, None)
        items = [rd_val(f, et, keep_arrays) for _ in range(n)]
        return ("array", et, n, items if keep_arrays or n <= 16 else None)
    raise ValueError(f"unknown gguf type {t}")


def main():
    path = sys.argv[1]
    dump_dir = sys.argv[sys.argv.index("--dump-templates") + 1] if "--dump-templates" in sys.argv else None
    with open(path, "rb") as f:
        if f.read(4) != b"GGUF":
            sys.exit("not a GGUF file")
        version = rd(f, "<I")
        n_tensors = rd(f, "<Q")
        n_kv = rd(f, "<Q")
        meta = {}
        for _ in range(n_kv):
            key = rd_str(f)
            t = rd(f, "<I")
            meta[key] = rd_val(f, t, keep_arrays=False)
        tensors = []
        for _ in range(n_tensors):
            name = rd_str(f)
            nd = rd(f, "<I")
            dims = [rd(f, "<Q") for _ in range(nd)]
            ttype = rd(f, "<I")
            off = rd(f, "<Q")
            tensors.append((name, dims, ttype, off))
        header_end = f.tell()
    align = meta.get("general.alignment", 32)
    data_start = (header_end + align - 1) // align * align
    file_size = os.path.getsize(path)
    order = sorted(range(len(tensors)), key=lambda i: tensors[i][3])
    sizes = {}
    for k, i in enumerate(order):
        nxt = tensors[order[k + 1]][3] if k + 1 < len(order) else file_size - data_start
        sizes[tensors[i][0]] = nxt - tensors[i][3]

    print(f"GGUF v{version}  tensors={n_tensors}  kv={n_kv}  file={file_size/2**30:.2f} GiB")
    for k, v in meta.items():
        if "chat_template" in k:
            print(f"{k} = <{len(v)} chars>")
            continue
        if isinstance(v, tuple):
            print(f"{k} = array[{v[2]}]" + (f" {v[3]}" if v[3] is not None else ""))
        elif isinstance(v, str) and len(v) > 200:
            print(f"{k} = <str {len(v)} chars> {v[:120]!r}...")
        else:
            print(f"{k} = {v!r}")

    print("\n--- largest tensors ---")
    for name, sz in sorted(sizes.items(), key=lambda kv: -kv[1])[:12]:
        t = next(t for t in tensors if t[0] == name)
        print(f"{sz/2**30:8.2f} GiB  {GGML_TYPES.get(t[2], t[2]):8} {t[1]}  {name}")

    groups = {}
    for name, dims, ttype, off in tensors:
        if name == "per_layer_token_embd.weight" or "per_layer" in name:
            g = "engram / per-layer n-gram table"
        elif "_exps" in name:
            g = "MoE routed experts (*_exps)"
        elif name.startswith("blk.") and name.split(".")[1].isdigit():
            g = "blocks, non-expert"
        elif "mtp" in name:
            g = "MTP head"
        else:
            g = "other (embeddings, output, norms)"
        groups[g] = groups.get(g, 0) + sizes[name]
    print("\n--- size by group ---")
    for g, sz in sorted(groups.items(), key=lambda kv: -kv[1]):
        print(f"{sz/2**30:8.2f} GiB  {g}")
    blk = {}
    for name, dims, ttype, off in tensors:
        p = name.split(".")
        if p[0] == "blk" and p[1].isdigit():
            b = int(p[1])
            e = blk.setdefault(b, [0, 0])
            e[1 if "_exps" in name else 0] += sizes[name]
    if blk:
        print("\n--- per block (non-expert MiB / expert MiB) ---")
        print("  ".join(f"{b}:{v[0]/2**20:.0f}/{v[1]/2**20:.0f}" for b, v in sorted(blk.items())))

    if dump_dir:
        os.makedirs(dump_dir, exist_ok=True)
        for k, v in meta.items():
            if "chat_template" in k and isinstance(v, str):
                out = os.path.join(dump_dir, k.replace("/", "_") + ".jinja")
                with open(out, "w", encoding="utf-8", newline="") as o:
                    o.write(v)
                print(f"\nwrote {out} ({len(v)} chars)")


if __name__ == "__main__":
    main()
