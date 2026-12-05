// C interface between the CrankUp iPad app and its RemoteIO host.
// All functions are called from the main thread; audio runs on the RemoteIO thread.
// The app configures AVAudioSession (route, sample rate, I/O buffer) before crank_start.
#pragma once
#ifdef __cplusplus
extern "C" {
#endif

typedef struct { int id, kind, enabled; float a, b, c, d; } CrankSpec;

typedef struct {
    float inputPeak, outputPeak, load;   // peaks since the last call; load = callback time / buffer time
    int overruns;                        // callbacks that took longer than their buffer
    int blocks;                          // callbacks since start
    int running;
    int frames;                          // frames in the last callback
    double rate;
} CrankMetrics;

// inputs: channels of the session's current input (0 runs without input, on silence).
// outputs: channels of the current output route. firstOutput: left channel of the pair.
// Returns 1 on success, 0 with crank_error() set.
int crank_start(int inputs, int inputChannel, int outputs, int firstOutput, double rate);
void crank_stop(void);
int crank_graph(const CrankSpec* specs, int count, float inputDb, float outputDb, int bypass);
int crank_impulse(int id, const float* samples, int count, int rate);
void crank_metrics(CrankMetrics* out);
const char* crank_error(void);

#ifdef __cplusplus
}
#endif
