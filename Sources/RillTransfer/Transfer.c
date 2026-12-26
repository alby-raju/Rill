#include "RillTransfer.h"

CURLcode rill_number(CURL *easy, CURLoption option, long value) {
    return curl_easy_setopt(easy, option, value);
}
CURLcode rill_text(CURL *easy, CURLoption option, const char *value) {
    return curl_easy_setopt(easy, option, value);
}

#define SET(option, value)                                                                         \
    do {                                                                                           \
        CURLcode result = curl_easy_setopt(easy, option, value);                                   \
        if (result != CURLE_OK)                                                                    \
            return result;                                                                         \
    } while (0)

// Apple's multi-SSL libcurl can select Secure Transport, which expects a
// Keychain identity rather than a separate PEM private key. Select the system
// OpenSSL-family backend (including LibreSSL) before the first easy handle.
void rill_select_pem_backend(void) { (void)curl_global_sslset(CURLSSLBACKEND_OPENSSL, NULL, NULL); }

CURLcode rill_key_pem(CURL *easy, const void *data, size_t length) {
    struct curl_blob key = {(void *)data, length, CURL_BLOB_COPY};
    SET(CURLOPT_SSLKEYTYPE, "PEM");
    SET(CURLOPT_SSLKEY_BLOB, &key);
    return CURLE_OK;
}

CURLcode rill_wire_headers(CURL *easy, void *context, curl_debug_callback debug) {
    SET(CURLOPT_DEBUGFUNCTION, debug);
    SET(CURLOPT_DEBUGDATA, context);
    SET(CURLOPT_VERBOSE, 1L);
    return CURLE_OK;
}

CURLcode rill_callbacks(CURL *easy, void *context, curl_write_callback write,
                        curl_write_callback header, curl_read_callback read,
                        curl_seek_callback seek, curl_xferinfo_callback progress,
                        struct curl_slist *fields) {
    SET(CURLOPT_WRITEFUNCTION, write);
    SET(CURLOPT_WRITEDATA, context);
    SET(CURLOPT_HEADERFUNCTION, header);
    SET(CURLOPT_HEADERDATA, context);
    SET(CURLOPT_READFUNCTION, read);
    SET(CURLOPT_READDATA, context);
    SET(CURLOPT_SEEKFUNCTION, seek);
    SET(CURLOPT_SEEKDATA, context);
    SET(CURLOPT_XFERINFOFUNCTION, progress);
    SET(CURLOPT_XFERINFODATA, context);
    SET(CURLOPT_NOPROGRESS, 0L);
    SET(CURLOPT_HTTPHEADER, fields);
    return CURLE_OK;
}
