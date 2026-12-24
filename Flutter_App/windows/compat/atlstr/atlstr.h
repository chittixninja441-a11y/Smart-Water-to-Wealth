#pragma once

// Minimal Win32 fallback shim for <atlstr.h> used ONLY when the optional
// MSVC ATL component is not installed (e.g., lean VS Build Tools setups).
// When real <atlstr.h> is available (e.g., GitHub Actions windows-latest),
// CMake never adds this directory to the include path.
#include <windows.h>

#include <string>

class CA2W {
 public:
  explicit CA2W(const char* src, UINT code_page = CP_ACP) {
    if (src != nullptr && src[0] != '\0') {
      const int needed = ::MultiByteToWideChar(code_page, 0, src, -1, nullptr, 0);
      if (needed > 1) {
        storage_.resize(static_cast<size_t>(needed));
        ::MultiByteToWideChar(code_page, 0, src, -1, storage_.data(), needed);
        storage_.resize(static_cast<size_t>(needed - 1));
      }
    }
    m_psz = const_cast<LPWSTR>(storage_.c_str());
  }

  CA2W(const CA2W&) = delete;
  CA2W& operator=(const CA2W&) = delete;

  operator LPCWSTR() const noexcept { return m_psz; }

  LPWSTR m_psz = nullptr;

 private:
  std::wstring storage_;
};

class CW2A {
 public:
  explicit CW2A(const wchar_t* src, UINT code_page = CP_ACP) {
    if (src != nullptr && src[0] != L'\0') {
      const int needed = ::WideCharToMultiByte(
          code_page, 0, src, -1, nullptr, 0, nullptr, nullptr);
      if (needed > 1) {
        storage_.resize(static_cast<size_t>(needed));
        ::WideCharToMultiByte(
            code_page, 0, src, -1, storage_.data(), needed, nullptr, nullptr);
        storage_.resize(static_cast<size_t>(needed - 1));
      }
    }
    m_psz = const_cast<LPSTR>(storage_.c_str());
  }

  CW2A(const CW2A&) = delete;
  CW2A& operator=(const CW2A&) = delete;

  operator LPCSTR() const noexcept { return m_psz; }

  LPSTR m_psz = nullptr;

 private:
  std::string storage_;
};
