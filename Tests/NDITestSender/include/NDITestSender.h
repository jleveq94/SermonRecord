#include <stdbool.h>
/// Test helper: sends 720p video and a tone over NDI from a background thread. Returns false without an NDI runtime.
bool ndi_test_sender_start(const char *name);
void ndi_test_sender_stop(void);
