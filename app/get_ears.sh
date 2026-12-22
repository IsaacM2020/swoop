#!/bin/bash
# Puts Fluid Speech Mini, Core ML build (FluidVoice, CC BY 4.0, 243 MB) where Swoop loads it:
# ~/Library/Application Support/Swoop/Fluid-Mini-CoreML. It runs on the Neural Engine from Swift through FluidAudio, no Python,
# and reads everything: live partials, finished phrases, dictation, class. Pinned commit, every file checksummed.
# Usage: app/get_ears.sh [folder that already holds these files]   (reused when its checksums match, else downloaded)
set -euo pipefail
REV=d81c3160dfe5a5e1f8f7267164a07d30617a3a1a
BASE="https://huggingface.co/FluidVoice-Labs/fluid-speech-mini-coreml/resolve/$REV"
DEST="$HOME/Library/Application Support/Swoop/Fluid-Mini-CoreML"
SRC="${1:-}"
FILES="d4beee43a6eab29b2adcc298f2e8582e8fb79d5fe3aa9f1ab692ade681ca369d Decoder.mlmodelc/analytics/coremldata.bin
6094d06d05c1ca4599c7b13c9a4ca7c00826ee2396796cf3084ce602a9884468 Decoder.mlmodelc/coremldata.bin
13fcb358af8b028703dc7f424fd149ce9524642de510f3d682b75d471b1a001d Decoder.mlmodelc/metadata.json
4ccd8ecbc7eb59bed7ad38d471bf6b78ef52a24500bf64619c549ed45fbee4e9 Decoder.mlmodelc/model.mil
d173e381488d07fd7648e2ccecbfb1bceff0457d75461550b26ba7fa2d23309a Decoder.mlmodelc/weights/weight.bin
3a3caa2c6aec983d94a5659eff09a00f77077147ea6726b8ddfdf022f0238ce9 Encoder.mlmodelc/analytics/coremldata.bin
494d8e2ce30b37bcdf494b3ba7ddf6e1bc921b9a59e369a9efd44d013ca3bf7d Encoder.mlmodelc/coremldata.bin
1a2229e2cc4c271e4876715c9e36aef18bc7287e35690022c7f3939d85260ea9 Encoder.mlmodelc/metadata.json
f96b7707936ea7ce5517c5b0f5c15cc634006bc58af1fe2587ac5979dd180343 Encoder.mlmodelc/model.mil
cf0b61022de8c698984a8c7185c2d093fa744694621881ff062c46fee2546131 Encoder.mlmodelc/weights/weight.bin
9e767d69e1092b27b28d9f236b9cbcded58ff3891e320cba7855e2c24e803d69 JointDecision.mlmodelc/analytics/coremldata.bin
284b235c08cd4769202af017f854deace69c0209c29f2253a2073bb68d58d38d JointDecision.mlmodelc/coremldata.bin
fe1ce083f9ff57524926a92fc264b0cf7d88f3ba9852f7acf9f59dcdf427e01f JointDecision.mlmodelc/metadata.json
1109ce72f6d014a6b99e49b41e83b3082d7555d74a6275838e7cbea42a6bd0ee JointDecision.mlmodelc/model.mil
f991f65979c1b3fee3db39a645aa87e6bef1a304ed1816d074b17479bea797fc JointDecision.mlmodelc/weights/weight.bin
9ba9550ad48438d0836ddab3da480b3b69ffa0aac7b7878b5a0039e7ab429411 LICENSE
05119420d65cf41d7434a83027c23f1360740d7e8c25d6b47263698ffe1f4c86 NOTICE
c9beeb989c8d66f8be11df59bc6df277ec76cee404f6865b46243835ef562f6d Preprocessor.mlmodelc/analytics/coremldata.bin
dbde3f2300842c1fd51ef3ff948a0bcffe65ffd2dca10707f2509f32c1d65b1d Preprocessor.mlmodelc/coremldata.bin
2a98699e22d279dd37fa1d238aeb1c6db1df0d6fad687775324157689d8f3acf Preprocessor.mlmodelc/metadata.json
4b8518a956450fec57f06c2a21bdffc26973f7f1fa6842fb38fe917f896b6b93 Preprocessor.mlmodelc/model.mil
129b76e3aeafa8afa3ea76d995b964b145fe83700d579f6ff42c4c38fa0968ea Preprocessor.mlmodelc/weights/weight.bin
5e6e1189fd8e9da59633b929a977c716d696b84aff6ab9b040423bc8b9c8b3be config.json
7ec60e05f1b24480736ec0eed40900f4626bce1fa9a60fd700ec7e2a59198735 parakeet_v3_vocab.json
7ec60e05f1b24480736ec0eed40900f4626bce1fa9a60fd700ec7e2a59198735 parakeet_vocab.json"
ok() { [ -f "$2" ] && [ "$(shasum -a 256 "$2" | cut -d' ' -f1)" = "$1" ]; }
while read -r sum f; do
  ok "$sum" "$DEST/$f" && continue
  mkdir -p "$(dirname "$DEST/$f")"
  if [ -n "$SRC" ] && ok "$sum" "$SRC/$f"; then cp -c "$SRC/$f" "$DEST/$f"
  else curl -fsL --retry 3 -o "$DEST/$f" "$BASE/$f"; ok "$sum" "$DEST/$f" || { echo "checksum mismatch: $f" >&2; exit 1; }
  fi
done <<< "$FILES"
echo "ears model: $DEST ($(du -sh "$DEST" | cut -f1))"
