#include "TDSCarKitCrypto.h"
#import "DirectAccessoryTransport.h"

#include "ikcp.h"

#include <stdbool.h>
bool tds_set_system_volume(float volume);

#include <stddef.h>
#include <stdint.h>
struct CWCarLinkSession;
struct CWCarLinkSession *cw_clink_open(const char *head_unit, const char *local, const char *directory);
bool cw_clink_format(struct CWCarLinkSession *session, const uint8_t *data, size_t length, uint32_t fps);
void cw_clink_video(struct CWCarLinkSession *session, const uint8_t *data, size_t length, int64_t pts, bool key);
// Local diagnostic snapshot: returns false if unavailable; fps < 0 until measured.
bool cw_clink_picture_snapshot(struct CWCarLinkSession *session, uint32_t *codec, uint32_t *width, uint32_t *height, double *fps);
void cw_clink_aac_format(struct CWCarLinkSession *session);
void cw_clink_aac(struct CWCarLinkSession *session, const uint8_t *data, size_t length, int64_t pts);
void cw_clink_voice_format(struct CWCarLinkSession *session, uint32_t stream, uint32_t sample_rate, uint8_t channels, bool telephony);
void cw_clink_voice_packet(struct CWCarLinkSession *session, uint32_t stream, const uint8_t *data, size_t length, int64_t pts);
void cw_clink_request_mic(struct CWCarLinkSession *session, uint32_t stream, uint32_t sample_rate);
size_t cw_clink_poll(struct CWCarLinkSession *session, uint8_t *target, size_t capacity);
void cw_clink_reply(struct CWCarLinkSession *session, const char *value);
void cw_clink_close(struct CWCarLinkSession *session);
