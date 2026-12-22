"""Makes Words.bin: every piece of a word the model knows, sorted so it can be found without loading anything, with its vector.
Pieces with capitals are left out, because questions are always in small letters."""
import json, struct, sys, numpy as np, torch
from safetensors import safe_open
folder, out = sys.argv[1], sys.argv[2]
vocab = json.load(open(folder + "/tokenizer.json"))["model"]["vocab"]
added = {a["content"]: a["id"] for a in json.load(open(folder + "/tokenizer.json"))["added_tokens"]}
with safe_open(folder + "/model.safetensors", "pt") as f: T = f.get_tensor("text_model.embeddings.token_embedding.weight").float()
bytes_ = {f"<0x{i:02X}>": i for i in range(256)}
keep = []
for w, i in vocab.items():
    if w in bytes_: keep.append((bytes([0xFF, bytes_[w]]), i))            # a single raw byte, for letters it has never seen
    elif w in ("<pad>", "<eos>", "<unk>"): keep.append((bytes([0xFE, i]), i))
    elif w in added or w != w.lower(): continue
    else: keep.append((w.encode("utf-8"), i))
keep.sort(key=lambda k: k[0]); n = len(keep); ids = torch.tensor([i for _, i in keep])
R = T[ids]; mean = R.mean(0); ev, U = torch.linalg.eigh(torch.cov((R - mean).T)); U = U.flip(1); P = (R - mean) @ U
A = 128; g = torch.Generator().manual_seed(1)
s8 = P[:, :A].abs().amax(1, keepdim=True).clamp(min=1e-6) / 127; I8 = (P[:, :A] / s8).round().clamp(-127, 127).to(torch.int8)
spread = P[:, A:].std(0); Y = P[:, A:] / spread; s4 = Y.std(1, keepdim=True).clamp(min=1e-6); Y = Y / s4
x = Y.flatten()[torch.randint(0, Y.numel(), (400000,), generator=g)]; c = x.quantile((torch.arange(16) + .5) / 16)
for _ in range(60):
    k = torch.bucketize(x, (c[1:] + c[:-1]) / 2); z = torch.zeros(16).index_add_(0, k, x); q = torch.zeros(16).index_add_(0, k, torch.ones(len(x))); c = torch.where(q > 0, z / q.clamp(min=1), c).sort().values
K = torch.bucketize(Y, (c[1:] + c[:-1]) / 2).to(torch.uint8); packed = (K[:, 0::2] | K[:, 1::2] << 4)
W = torch.cat([I8 * s8, c[K.long()] * s4 * spread], 1) @ U.T + mean
print(n, "pieces; the vectors are", round(torch.nn.functional.cosine_similarity(W, R).mean().item(), 4), "the same")
text = b"".join(k for k, _ in keep); ends = np.cumsum([0] + [len(k) for k, _ in keep], dtype=np.uint32)
with open(out, "wb") as f:
    f.write(struct.pack("<4sIII", b"WORD", n, len(text), A))
    f.write(ends.tobytes()); f.write(np.array([i for _, i in keep], dtype=np.uint32).tobytes()); f.write(text); f.write(b"\0" * (-f.tell() % 16))
    f.write(U.T.contiguous().numpy().astype("<f4").tobytes()); f.write(mean.numpy().astype("<f4").tobytes()); f.write(spread.numpy().astype("<f4").tobytes()); f.write(c.numpy().astype("<f4").tobytes())
    rows = np.concatenate([s8.numpy().astype("<f4").view(np.uint8), s4.numpy().astype("<f4").view(np.uint8), I8.numpy().view(np.uint8), packed.numpy()], 1); print("bytes a piece:", rows.shape[1]); f.write(rows.tobytes())
    print("file:", round(f.tell() / 1e6, 1), "MB")
