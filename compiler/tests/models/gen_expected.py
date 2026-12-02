# gen_expected.py — writes qwen35_decode.expected: the token ids the Hugging
# Face reference gives for the prompts qwen35_decode.xc runs (its tokenizer,
# then greedy decoding with transformers, bf16 weights computed in f32).
#
#   python3 gen_expected.py <model directory> > qwen35_decode.expected
#
# Needs torch and transformers (a scratch virtual environment is enough).
import sys, torch, torch.nn as nn, torch.nn.functional as F
from transformers import AutoTokenizer, Qwen3_5ForConditionalGeneration
M = sys.argv[1]
PROMPTS = [("The capital of France is", 24), ("Here are three facts about octopuses:\n1.", 40)]
tok = AutoTokenizer.from_pretrained(M)
m = Qwen3_5ForConditionalGeneration.from_pretrained(M, dtype=torch.bfloat16, attn_implementation='eager').eval()
def lin_fwd(self, x):
    return F.linear(x.float(), self.weight.float(), None if self.bias is None else self.bias.float())
nn.Linear.forward = lin_fwd
for mod in m.model.language_model.modules():
    if isinstance(mod, nn.Linear): continue
    for n, p in list(mod.named_parameters(recurse=False)): p.data = p.data.float()
with torch.no_grad():
    for text, count in PROMPTS:
        ids = tok.encode(text)
        out = m.generate(torch.tensor([ids]), max_new_tokens=count, do_sample=False)[0][len(ids):].tolist()
        print('prompt: ' + ' '.join(map(str, ids)))
        print('generated: ' + ' '.join(map(str, out)))
