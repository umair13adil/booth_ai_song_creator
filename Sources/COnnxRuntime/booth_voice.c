#include "booth_voice.h"

#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>

#include "ort/onnxruntime_c_api.h"

struct BoothVoice {
    const OrtApi *api;
    OrtEnv *env;
    OrtSession *session;
    OrtMemoryInfo *cpu;
};

static void say(char *why, size_t n, const char *text) {
    if (why && n) snprintf(why, n, "%s", text ? text : "unknown error");
}

/// True when `s` is an error: its message goes to `why`.
static int failed(const OrtApi *api, OrtStatus *s, char *why, size_t n) {
    if (!s) return 0;
    say(why, n, api->GetErrorMessage(s));
    api->ReleaseStatus(s);
    return 1;
}

BoothVoice *booth_voice_open(const char *library, const char *model, int threads, char *why, size_t n) {
    // ONNX Runtime stays loaded once opened: it doesn't like being unloaded.
    void *lib = dlopen(library, RTLD_NOW | RTLD_LOCAL);
    if (!lib) { say(why, n, dlerror()); return NULL; }
    const OrtApiBase *(*base)(void) = (const OrtApiBase *(*)(void))dlsym(lib, "OrtGetApiBase");
    if (!base) { say(why, n, "that isn't ONNX Runtime"); return NULL; }
    const OrtApi *api = base()->GetApi(ORT_API_VERSION);
    if (!api) { say(why, n, "this ONNX Runtime is older than Booth needs"); return NULL; }

    BoothVoice *v = calloc(1, sizeof(BoothVoice));
    if (!v) { say(why, n, "out of memory"); return NULL; }
    v->api = api;
    OrtSessionOptions *o = NULL;
    if (failed(api, api->CreateEnv(ORT_LOGGING_LEVEL_ERROR, "Booth", &v->env), why, n)) goto fail;
    // Booth reports nothing about anyone.
    if (failed(api, api->DisableTelemetryEvents(v->env), why, n)) goto fail;
    if (failed(api, api->CreateSessionOptions(&o), why, n)) goto fail;
    if (threads > 0 && failed(api, api->SetIntraOpNumThreads(o, threads), why, n)) goto fail;
    if (failed(api, api->SetSessionGraphOptimizationLevel(o, ORT_ENABLE_ALL), why, n)) goto fail;
    // Gives memory back between steps instead of holding on to all of it, as the Windows app does.
    if (failed(api, api->DisableCpuMemArena(o), why, n)) goto fail;
    if (failed(api, api->CreateSession(v->env, model, o, &v->session), why, n)) goto fail;
    if (failed(api, api->CreateCpuMemoryInfo(OrtDeviceAllocator, OrtMemTypeDefault, &v->cpu), why, n)) goto fail;
    api->ReleaseSessionOptions(o);
    return v;

fail:
    if (o) api->ReleaseSessionOptions(o);
    booth_voice_close(v);
    return NULL;
}

int booth_voice_run(BoothVoice *v, const char *input_name, const float *input, const char *output_name, float *output,
                    const int64_t *shape, size_t rank, char *why, size_t n) {
    const OrtApi *api = v->api;
    size_t count = 1;
    for (size_t i = 0; i < rank; i++) count *= (size_t)shape[i];
    OrtValue *in = NULL, *out = NULL;
    int result = -1;
    if (failed(api, api->CreateTensorWithDataAsOrtValue(v->cpu, (void *)input, count * sizeof(float), shape, rank,
                                                        ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &in), why, n)) goto done;
    // The answer is written straight into `output`.
    if (failed(api, api->CreateTensorWithDataAsOrtValue(v->cpu, output, count * sizeof(float), shape, rank,
                                                        ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &out), why, n)) goto done;
    const OrtValue *inputs[1] = {in};
    if (failed(api, api->Run(v->session, NULL, &input_name, inputs, 1, &output_name, 1, &out), why, n)) goto done;
    result = 0;
done:
    if (in) api->ReleaseValue(in);
    if (out) api->ReleaseValue(out);
    return result;
}

void booth_voice_close(BoothVoice *v) {
    if (!v) return;
    if (v->cpu) v->api->ReleaseMemoryInfo(v->cpu);
    if (v->session) v->api->ReleaseSession(v->session);
    if (v->env) v->api->ReleaseEnv(v->env);
    free(v);
}
