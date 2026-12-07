#ifndef AUDIO_PROMPTS_H
#define AUDIO_PROMPTS_H

#include <stdint.h>

#define AUDIO_BOOT_LEN 233088U
extern const int16_t audio_boot[233088];

#define AUDIO_INSTRUCTIONS_LEN 137856U
extern const int16_t audio_instructions[137856];

#define AUDIO_LISTENING_LEN 89216U
extern const int16_t audio_listening[89216];

#define AUDIO_GRANTED_LEN 140160U
extern const int16_t audio_granted[140160];

#define AUDIO_DENIED_LEN 97536U
extern const int16_t audio_denied[97536];

#define AUDIO_INCOMPLETE_LEN 71424U
extern const int16_t audio_incomplete[71424];

#define AUDIO_RETRY_LEN 81024U
extern const int16_t audio_retry[81024];

#define AUDIO_READY_LEN 30720U
extern const int16_t audio_ready[30720];

#endif