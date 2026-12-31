#pragma once

#include <windows.h>

#include <bcrypt.h>

#include <string>

// SHA-256 шестнадцатеричными цифрами. Пустая строка: система не смогла посчитать.
inline std::string Sha256Hex(const void* data, ULONG size) {
  UCHAR digest[32] = {};
  PUCHAR input = static_cast<PUCHAR>(const_cast<void*>(data));
  if (::BCryptHash(BCRYPT_SHA256_ALG_HANDLE, nullptr, 0, input, size, digest, sizeof(digest)) != 0) return std::string();
  static constexpr char kDigits[] = "0123456789abcdef";
  std::string text;
  text.reserve(2 * sizeof(digest));
  for (const UCHAR byte : digest) {
    text.push_back(kDigits[byte >> 4]);
    text.push_back(kDigits[byte & 15]);
  }
  return text;
}
