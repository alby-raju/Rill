#pragma once
#include <curl/curl.h>
#include <zlib.h>

static inline long rill_http11(void) { return (long)CURL_HTTP_VERSION_1_1; }
static inline long rill_netrc_optional(void) { return (long)CURL_NETRC_OPTIONAL; }
static inline long rill_digest(void) { return (long)CURLAUTH_DIGEST; }

// Swift cannot call curl_easy_setopt's variadic interface. Keep options typed
// and give each synchronous transfer sole ownership of its callback context.
CURLcode rill_number(CURL *easy, CURLoption option, long value);
CURLcode rill_text(CURL *easy, CURLoption option, const char *value);
void rill_select_pem_backend(void);
CURLcode rill_perform(CURL *easy, unsigned int *tls_error);
CURLcode rill_key_pem(CURL *easy, const void *data, size_t length);
CURLcode rill_wire_headers(CURL *easy, void *context, curl_debug_callback debug);
CURLcode rill_callbacks(CURL *easy, void *context, curl_write_callback write,
                        curl_write_callback header, curl_read_callback read,
                        curl_seek_callback seek, curl_xferinfo_callback progress,
                        struct curl_slist *fields);
