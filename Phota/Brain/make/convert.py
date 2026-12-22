"""SigLIP 2 (Apache-2.0) to Core ML: one model that looks at pictures, one that reads a question.
Layout and attention follow Apple's advice for the Neural Engine: (batch, channels, 1, length), one head at a time."""
import sys, time, warnings, numpy as np, torch, torch.nn as nn, torch.nn.functional as F
warnings.filterwarnings("ignore")
import coremltools as ct, coremltools.optimize.coreml as cto
from transformers import AutoModel
folder, side, out, bits = sys.argv[1], int(sys.argv[2]), sys.argv[3], [int(b) for b in sys.argv[4].split(",")]
torch.set_grad_enabled(False)
src = AutoModel.from_pretrained(folder, dtype=torch.float32).eval()

def conv(l):
    c = nn.Conv2d(l.in_features, l.out_features, 1, bias=l.bias is not None)
    c.weight.copy_(l.weight[:, :, None, None])
    if l.bias is not None: c.bias.copy_(l.bias)
    return c

class Norm(nn.Module):
    """LayerNorm over the channels."""
    def __init__(s, n):
        super().__init__(); s.w = nn.Parameter(n.weight[None, :, None, None].clone()); s.b = nn.Parameter(n.bias[None, :, None, None].clone()); s.eps = n.eps
    def forward(s, x):
        x = x - x.mean(1, keepdim=True)
        return x * torch.rsqrt((x * x).mean(1, keepdim=True) + s.eps) * s.w + s.b

def attend(q, k, v, heads):
    d = q.shape[1] // heads; res = []
    for a, b, c in zip(q.split(d, 1), k.transpose(1, 3).split(d, 3), v.split(d, 1)):
        w = (torch.einsum("bchq,bkhc->bkhq", a, b) * d ** -0.5).softmax(1)
        res.append(torch.einsum("bkhq,bchk->bchq", w, c))
    return torch.cat(res, 1)

class Layer(nn.Module):
    def __init__(s, l):
        super().__init__(); a = l.self_attn
        s.n1, s.n2, s.q, s.k, s.v, s.o = Norm(l.layer_norm1), Norm(l.layer_norm2), conv(a.q_proj), conv(a.k_proj), conv(a.v_proj), conv(a.out_proj)
        s.up, s.down, s.heads = conv(l.mlp.fc1), conv(l.mlp.fc2), a.num_heads
    def forward(s, x):
        y = s.n1(x); x = x + s.o(attend(s.q(y), s.k(y), s.v(y), s.heads))
        return x + s.down(F.gelu(s.up(s.n2(x)), approximate="tanh"))

def unit(x):
    x = x.flatten(1); return x * torch.rsqrt((x * x).sum(1, keepdim=True))

class Eye(nn.Module):
    def __init__(s, m):
        super().__init__(); h = m.head; w = h.attention.in_proj_weight; b = h.attention.in_proj_bias; n = w.shape[1]
        s.patch = m.embeddings.patch_embedding; s.place = nn.Parameter(m.embeddings.position_embedding.weight.T[None, :, None, :].clone())
        s.layers = nn.ModuleList(Layer(l) for l in m.encoder.layers); s.last = Norm(m.post_layernorm)
        def part(i):
            c = nn.Conv2d(n, n, 1); c.weight.copy_(w[i*n:(i+1)*n, :, None, None]); c.bias.copy_(b[i*n:(i+1)*n]); return c
        s.probe = nn.Parameter(part(0)(h.probe.transpose(1, 2)[:, :, None, :]).clone()); s.k, s.v, s.o = part(1), part(2), conv(h.attention.out_proj)
        s.n, s.up, s.down, s.heads = Norm(h.layernorm), conv(h.mlp.fc1), conv(h.mlp.fc2), h.attention.num_heads
    def forward(s, x):
        x = s.patch(x).flatten(2).unsqueeze(2) + s.place
        for l in s.layers: x = l(x)
        x = s.last(x)
        x = s.o(attend(s.probe, s.k(x), s.v(x), s.heads))
        return unit(x + s.down(F.gelu(s.up(s.n(x)), approximate="tanh")))

class Ear(nn.Module):
    """Takes the vectors of 64 words. Looking those up is a table in the app itself."""
    def __init__(s, m):
        super().__init__(); s.place = nn.Parameter(m.embeddings.position_embedding.weight.T[None, :, None, :].clone())
        s.layers = nn.ModuleList(Layer(l) for l in m.encoder.layers); s.last = Norm(m.final_layer_norm); s.head = conv(m.head)
    def forward(s, x):
        x = x + s.place
        for l in s.layers: x = l(x)
        return unit(s.head(s.last(x)[:, :, :, -1:]))

eye, ear = Eye(src.vision_model).eval(), Ear(src.text_model).eval()
px = torch.rand(2, 3, side, side) * 2 - 1
a, b = eye(px), F.normalize(src.vision_model(pixel_values=px).pooler_output, dim=-1); print("eye same as the original:", (a * b).sum(1).min().item())
ids = torch.randint(5, 9000, (2, 64)); e = src.text_model.embeddings.token_embedding(ids).transpose(1, 2).unsqueeze(2)
a, b = ear(e), F.normalize(src.text_model(input_ids=ids).pooler_output, dim=-1); print("ear same as the original:", (a * b).sum(1).min().item())

def save(model, name, inputs):
    t = time.time()
    m = ct.convert(model, inputs=inputs, outputs=[ct.TensorType(name="print", dtype=np.float16)], minimum_deployment_target=ct.target.macOS15, compute_precision=ct.precision.FLOAT16, skip_model_load=True)
    m.short_description = "SigLIP 2 by Google, Apache License 2.0. Converted for Phota."; m.license = "Apache-2.0"; m.author = "Google"
    m.save(f"{out}/{name}-16.mlpackage"); print(name, "converted in", round(time.time() - t), "s")
    for n in bits:
        t = time.time()
        c = cto.palettize_weights(m, cto.OptimizationConfig(global_config=cto.OpPalettizerConfig(nbits=n, mode="kmeans", granularity="per_grouped_channel", group_size=16, weight_threshold=2048)))
        c.save(f"{out}/{name}-{n}.mlpackage"); print(name, n, "bits in", round(time.time() - t), "s", flush=True)
which = sys.argv[5] if len(sys.argv) > 5 else "both"
if which in ("both", "eye"): save(torch.jit.trace(eye, px[:1]), "Eye", [ct.ImageType(name="picture", shape=(1, 3, side, side), scale=1 / 127.5, bias=[-1, -1, -1], color_layout=ct.colorlayout.RGB)])
if which in ("both", "ear"): save(torch.jit.trace(ear, e[:1]), "Ear", [ct.TensorType(name="words", shape=(1, 768, 1, 64), dtype=np.float16)])
