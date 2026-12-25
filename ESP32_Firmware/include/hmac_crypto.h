#pragma once
#include <stddef.h>
#include <stdint.h>

namespace w2w {

// Computes HMAC-SHA256 and outputs 64 lowercase hex chars + NUL (outHex size >= 65).
bool hmacSha256Hex(const char* key, const uint8_t* msg, size_t msgLen,
                   char outHex[65]);
bool hmacSha256Hex(const char* key, const char* msg, char outHex[65]);

// Computes SHA-256 of (saltHex + value) -> 64 lowercase hex chars + NUL.
bool sha256SaltedHex(const char* saltHex, const char* value, char outHex[65]);

// Computes SHA-256 of raw bytes -> 64 lowercase hex chars + NUL.
bool sha256Hex(const uint8_t* data, size_t len, char outHex[65]);

// Cryptographic random hex string using ESP32 hardware RNG (outHex >= numBytes*2+1).
void randomHexLower(size_t numBytes, char* outHex);

}  // namespace w2w
