#pragma once
#include <stdint.h>
#include <stddef.h>
#if defined(_WIN32)
#define FW_VIDEO_API __declspec(dllexport)
#else
#define FW_VIDEO_API __attribute__((visibility("default")))
#endif
#ifdef __cplusplus
extern "C" {
#endif
typedef struct { uint8_t *pixels; int width, height, count, channels; } fw_video;
typedef void (*fw_progress)(int step, int total, void *userdata);
typedef struct fw_job fw_job;
FW_VIDEO_API fw_job *fw_job_create(void);
FW_VIDEO_API void fw_job_cancel(fw_job *job);
FW_VIDEO_API void fw_job_free(fw_job *job);
// Every returned buffer is owned by the caller until fw_video_free.
FW_VIDEO_API int fw_video_generate(fw_job *job, const char *dit, const char *t5, const char *vae, const char *prompt,
                      int width, int height, int frames, int64_t seed,
                      fw_progress progress, void *userdata, fw_video **out);
FW_VIDEO_API int fw_video_prepare(fw_job *job, const char *original, const char *destination_q8);
FW_VIDEO_API void fw_video_free(fw_video *video);
FW_VIDEO_API const char *fw_video_error(void);
FW_VIDEO_API int fw_video_port_version(void);
// The optional VACE probe accepts a 128 × 128 RGB8 start and an optional end.
// frame_count must be 5 or 33. The returned frames use the same ownership as fw_video_generate.
FW_VIDEO_API int fw_vace_probe_version(void);
FW_VIDEO_API int fw_vace_probe(fw_job *job, const char *dit, const char *t5, const char *vae, const char *prompt,
    const uint8_t *start_rgb, size_t start_bytes, const uint8_t *end_rgb, size_t end_bytes,
    int frame_count, int64_t seed, fw_video **out);
#ifdef __cplusplus
}
#endif
