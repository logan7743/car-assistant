#!/bin/bash
# Builds the speech engine (sherpa-onnx, Apache 2.0) for iPhone from its official source and downloads the two models. Run it once.
# It needs cmake and takes 20 to 60 minutes. Afterwards build.sh includes the engine by itself, and `tools/build-ears.sh send` puts the models on the phone.
set -euo pipefail; cd "$(dirname "$0")/.."
V=2.0.4; MODEL=sherpa-onnx-nemo-parakeet_tdt_transducer_110m-en-36000-int8; FROM=https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models
E=$PWD/build/ears; mkdir -p "$E/model"
if [ "${1:-}" = send ]; then
  COPYFILE_DISABLE=1 tar --no-xattrs -C "$E/model" -cf - . | ./phone.sh 'mkdir -p ~/assistant/ears && tar -xf - -C ~/assistant/ears && ls ~/assistant/ears'; exit
fi
[ -f "$E/model/silero_vad.int8.onnx" ] || curl -fL "$FROM/silero_vad.int8.onnx" -o "$E/model/silero_vad.int8.onnx"
if [ ! -f "$E/model/tokens.txt" ]; then
  curl -fL "$FROM/$MODEL.tar.bz2" | tar -xjf - -C "$E"
  for f in encoder.int8.onnx decoder.int8.onnx joiner.int8.onnx tokens.txt; do mv "$E/$MODEL/$f" "$E/model/"; done
fi
[ -d "$E/src" ] || git clone -q --depth 1 -b "v$V" https://github.com/k2-fsa/sherpa-onnx "$E/src"
B=$E/src/build-ios; mkdir -p "$B"; cd "$B"
# The engine's own script builds for the simulator too. This builds only for the phone, which takes a third of the time.
R=$(sed -n 's/.*ONNXRUNTIME_VERSION:-\([0-9.]*\)}.*/\1/p' ../build-ios.sh); D=$B/ios-onnxruntime/$R
if [ ! -d "$D/onnxruntime.xcframework" ]; then
  mkdir -p "$D"; curl -fL "https://github.com/csukuangfj/onnxruntime-libs/releases/download/v$R/onnxruntime-ios-static-xcframework-$R.xcframework.zip" -o o.zip; unzip -q -o o.zip -d "$D"; rm o.zip
fi
export SHERPA_ONNXRUNTIME_LIB_DIR=$D/onnxruntime.xcframework/ios-arm64 SHERPA_ONNXRUNTIME_INCLUDE_DIR=$D/onnxruntime.xcframework/ios-arm64/onnxruntime.framework/Headers
OFF=(); for x in PYTHON BINARY TESTS CHECK PORTAUDIO JNI WEBSOCKET TTS SPEAKER_DIARIZATION; do OFF+=("-DSHERPA_ONNX_ENABLE_$x=OFF"); done
cmake -S .. -B build/os64 -DCMAKE_TOOLCHAIN_FILE="$E/src/toolchains/ios.toolchain.cmake" -DPLATFORM=OS64 -DDEPLOYMENT_TARGET=16.0 -DENABLE_BITCODE=0 -DENABLE_ARC=1 \
  -DENABLE_VISIBILITY=0 -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DSHERPA_ONNX_ENABLE_C_API=ON "${OFF[@]}" > conf.log 2>&1 || { tail -15 conf.log; exit 1; }
nice cmake --build build/os64 -j "${JOBS:-3}" > make.log 2>&1 || { grep -m5 error make.log; exit 1; }
mkdir -p "$E/include/sherpa-onnx/c-api"; cp "$E/src/sherpa-onnx/c-api/c-api.h" "$E/include/sherpa-onnx/c-api/"
libtool -static -o "$E/libears.a.new" build/os64/lib/*.a "$SHERPA_ONNXRUNTIME_LIB_DIR/onnxruntime.framework/onnxruntime" 2>/dev/null; mv "$E/libears.a.new" "$E/libears.a"
echo "Built $E/libears.a. Next: tools/build-ears.sh send, then ./deploy.sh"
