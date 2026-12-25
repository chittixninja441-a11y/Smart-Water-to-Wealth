#include "hmac_crypto.h"

#include <esp_system.h>
#include <mbedtls/md.h>
#include <mbedtls/sha256.h>
#include <string.h>

#include "protocol_logic.h"

namespace w2w {

bool hmacSha256Hex(const char* key, const uint8_t* msg, size_t msgLen,
                   char outHex[65]) {
  if (!key || (!msg && msgLen > 0) || !outHex) return false;
  const mbedtls_md_info_t* info = mbedtls_md_info_from_type(MBEDTLS_MD_SHA256);
  if (!info) return false;

  uint8_t digest[32]{};
  int rc = mbedtls_md_hmac(
      info, reinterpret_cast<const unsigned char*>(key), strlen(key),
      reinterpret_cast<const unsigned char*>(msg), msgLen, digest);
  if (rc != 0) return false;

  bytesToHexLower(digest, sizeof(digest), outHex);
  return true;
}

bool hmacSha256Hex(const char* key, const char* msg, char outHex[65]) {
  if (!msg) msg = "";
  return hmacSha256Hex(key, reinterpret_cast<const uint8_t*>(msg), strlen(msg),
                       outHex);
}

bool sha256SaltedHex(const char* saltHex, const char* value, char outHex[65]) {
  if (!saltHex || !value || !outHex) return false;
  mbedtls_sha256_context ctx;
  mbedtls_sha256_init(&ctx);
  uint8_t digest[32]{};
  bool ok = true;
  if (mbedtls_sha256_starts_ret(&ctx, 0) != 0) ok = false;
  if (ok && mbedtls_sha256_update_ret(
                &ctx, reinterpret_cast<const unsigned char*>(saltHex),
                strlen(saltHex)) != 0) {
    ok = false;
  }
  if (ok && mbedtls_sha256_update_ret(
                &ctx, reinterpret_cast<const unsigned char*>(value),
                strlen(value)) != 0) {
    ok = false;
  }
  if (ok && mbedtls_sha256_finish_ret(&ctx, digest) != 0) ok = false;
  mbedtls_sha256_free(&ctx);
  if (!ok) return false;
  bytesToHexLower(digest, sizeof(digest), outHex);
  return true;
}

bool sha256Hex(const uint8_t* data, size_t len, char outHex[65]) {
  if ((!data && len > 0) || !outHex) return false;
  mbedtls_sha256_context ctx;
  mbedtls_sha256_init(&ctx);
  uint8_t digest[32]{};
  bool ok = mbedtls_sha256_starts_ret(&ctx, 0) == 0 &&
            mbedtls_sha256_update_ret(&ctx, data, len) == 0 &&
            mbedtls_sha256_finish_ret(&ctx, digest) == 0;
  mbedtls_sha256_free(&ctx);
  if (!ok) return false;
  bytesToHexLower(digest, sizeof(digest), outHex);
  return true;
}

void randomHexLower(size_t numBytes, char* outHex) {
  if (!outHex || numBytes == 0) return;
  uint8_t buf[32]{};
  size_t done = 0;
  while (done < numBytes) {
    const size_t chunk =
        (numBytes - done) > sizeof(buf) ? sizeof(buf) : (numBytes - done);
    esp_fill_random(buf, chunk);
    bytesToHexLower(buf, chunk, outHex + done * 2);
    done += chunk;
  }
  outHex[numBytes * 2] = '\0';
}

}  // namespace w2w
