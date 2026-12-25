#include <atomic>
#include <cmath>
#include <cstring>
#include <dlfcn.h>
#include <thread>
#include <vector>
#include "Processing.NDI.Lib.h"
extern "C" {
#include "NDITestSender.h"
}

static std::atomic<bool> running{false};
static std::thread worker;

bool ndi_test_sender_start(const char *name) {
    void *lib = dlopen("/usr/local/lib/libndi.dylib", RTLD_NOW);
    if (!lib) return false;
    auto create = (decltype(&NDIlib_send_create))dlsym(lib, "NDIlib_send_create");
    auto destroy = (decltype(&NDIlib_send_destroy))dlsym(lib, "NDIlib_send_destroy");
    auto video = (decltype(&NDIlib_send_send_video_v2))dlsym(lib, "NDIlib_send_send_video_v2");
    auto audio = (decltype(&NDIlib_send_send_audio_v2))dlsym(lib, "NDIlib_send_send_audio_v2");
    if (!create || !destroy || !video || !audio) return false;
    NDIlib_send_create_t settings;
    settings.p_ndi_name = name;
    settings.clock_video = true;
    settings.clock_audio = false;
    NDIlib_send_instance_t sender = create(&settings);
    if (!sender) return false;
    running = true;
    worker = std::thread([=] {
        std::vector<uint8_t> pixels(1280 * 720 * 2);
        std::vector<float> samples(1600 * 2);
        for (int frame = 0; running; frame++) {
            memset(pixels.data(), 60 + frame % 100, pixels.size());
            for (int i = 0; i < 1600; i++) samples[i] = samples[1600 + i] = 0.3f * sinf((frame * 1600 + i) * 0.05f);
            NDIlib_audio_frame_v2_t a;
            a.sample_rate = 48000; a.no_channels = 2; a.no_samples = 1600;
            a.p_data = samples.data(); a.channel_stride_in_bytes = 1600 * sizeof(float);
            audio(sender, &a);
            NDIlib_video_frame_v2_t v;
            v.xres = 1280; v.yres = 720; v.FourCC = NDIlib_FourCC_type_UYVY;
            v.frame_rate_N = 30; v.frame_rate_D = 1;
            v.p_data = pixels.data(); v.line_stride_in_bytes = 1280 * 2;
            video(sender, &v);
        }
        destroy(sender);
    });
    return true;
}

void ndi_test_sender_stop(void) {
    running = false;
    if (worker.joinable()) worker.join();
}
