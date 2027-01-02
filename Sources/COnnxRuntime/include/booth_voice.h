// Booth's small door into Microsoft's ONNX Runtime for the voice model ("Extract a vocal").
// ONNX Runtime isn't linked into Booth: the build script puts Microsoft's macOS release inside Booth.app, and this
// opens it while Booth runs, so Booth builds and starts without it.
#ifndef BOOTH_VOICE_H
#define BOOTH_VOICE_H

#include <stddef.h>
#include <stdint.h>

typedef struct BoothVoice BoothVoice;

/// Opens `model` with the ONNX Runtime library at `library`, on the processor. `threads` 0 lets ONNX Runtime choose.
/// Returns NULL and puts the reason in `why` when it can't.
BoothVoice *booth_voice_open(const char *library, const char *model, int threads, char *why, size_t why_size);

/// One float tensor in, one float tensor of the same shape out. Returns 0, or -1 with the reason in `why`.
int booth_voice_run(BoothVoice *voice, const char *input_name, const float *input, const char *output_name, float *output,
                    const int64_t *shape, size_t rank, char *why, size_t why_size);

void booth_voice_close(BoothVoice *voice);

#endif
