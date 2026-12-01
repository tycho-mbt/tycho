// Native shim for laplaceliu/tycho_io.
//
// Deliberately small: stdio only. This is the code that used to live inside
// tycho_shader (which also links shaderc/stb), extracted so that image loading
// does not drag a shader compiler into every binary.
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <io.h>
#include <direct.h>
#include <windows.h>
#else
#include <unistd.h>
#include <time.h>
#endif
#ifdef __APPLE__
#include <mach-o/dyld.h>
#endif

#include "moonbit.h"

#ifdef _WIN32
#define TYCHO_IO_READ_OK(p) (_access((p), 0) == 0)
#else
#define TYCHO_IO_READ_OK(p) (access((p), R_OK) == 0)
#endif

static void tycho_io_dirname(char *p) {
  char *slash = NULL;
  for (char *q = p; *q; q++) {
    if (*q == '/' || *q == '\\') slash = q;
  }
  if (slash) *slash = 0;
  else p[0] = 0;
}

static int tycho_io_exe_path(char *out, size_t n) {
#ifdef _WIN32
  DWORD k = GetModuleFileNameA(NULL, out, (DWORD)n);
  if (k == 0 || k >= n) return 0;
#elif defined(__APPLE__)
  uint32_t sz = (uint32_t)n;
  if (_NSGetExecutablePath(out, &sz) != 0) return 0;
#else
  ssize_t k = readlink("/proc/self/exe", out, n - 1);
  if (k <= 0) return 0;
  out[k] = 0;
#endif
  return 1;
}

// Try the path as given, then walk up from the executable directory. Examples
// live several levels below the repository root, so a path written relative to
// that root only resolves through the walk-up.
static int tycho_io_resolve(const char *rel, char *out, size_t outsz) {
  if (TYCHO_IO_READ_OK(rel)) {
    snprintf(out, outsz, "%s", rel);
    return 1;
  }
  char exe[1024];
  if (!tycho_io_exe_path(exe, sizeof exe)) return 0;
  char dir[1024];
  snprintf(dir, sizeof dir, "%s", exe);
  for (int i = 0; i < 12; i++) {
    tycho_io_dirname(dir);
    char cand[1280];
    snprintf(cand, sizeof cand, "%s/%s", dir, rel);
    if (TYCHO_IO_READ_OK(cand)) {
      snprintf(out, outsz, "%s", cand);
      return 1;
    }
    if (dir[0] == 0) break;
  }
  return 0;
}

static uint8_t *tycho_io_empty(void) {
  return (uint8_t *)moonbit_make_bytes(0, 0);
}

MOONBIT_FFI_EXPORT uint8_t *tycho_io_read_file(
    const uint8_t *path, int32_t plen) {
  if (plen <= 0 || plen >= 1024) return tycho_io_empty();
  char rel[1024];
  memcpy(rel, path, (size_t)plen);
  rel[plen] = 0;

  char p[1280];
  if (!tycho_io_resolve(rel, p, sizeof p)) return tycho_io_empty();

  FILE *f = fopen(p, "rb");
  if (!f) return tycho_io_empty();
  if (fseek(f, 0, SEEK_END) != 0) {
    fclose(f);
    return tycho_io_empty();
  }
  long sz = ftell(f);
  if (sz <= 0) {
    fclose(f);
    return tycho_io_empty();
  }
  if (fseek(f, 0, SEEK_SET) != 0) {
    fclose(f);
    return tycho_io_empty();
  }
  uint8_t *out = (uint8_t *)moonbit_make_bytes((int32_t)sz, 0);
  size_t got = fread(out, 1, (size_t)sz, f);
  fclose(f);
  if (got != (size_t)sz) return tycho_io_empty();
  return out;
}

MOONBIT_FFI_EXPORT int32_t tycho_io_write_file(
    const uint8_t *path, int32_t plen, const uint8_t *data, int32_t dlen) {
  if (plen <= 0 || plen >= 1024 || dlen < 0) return 0;
  char p[1024];
  memcpy(p, path, (size_t)plen);
  p[plen] = '\0';
  // Writes are not resolved: a caller that says "out/x.png" means exactly that,
  // and the walk-up search would only be able to find existing files anyway.
  FILE *f = fopen(p, "wb");
  if (!f) return 0;
  size_t written = dlen > 0 ? fwrite(data, 1, (size_t)dlen, f) : 0;
  int closed = fclose(f);
  return (written == (size_t)dlen && closed == 0) ? 1 : 0;
}

MOONBIT_FFI_EXPORT int32_t tycho_io_asset_exists(
    const uint8_t *path, int32_t plen) {
  if (plen <= 0 || plen >= 1024) return 0;
  char rel[1024];
  memcpy(rel, path, (size_t)plen);
  rel[plen] = 0;
  char p[1280];
  return tycho_io_resolve(rel, p, sizeof p) ? 1 : 0;
}

MOONBIT_FFI_EXPORT uint64_t tycho_io_now_ms(void) {
#ifdef _WIN32
  return (uint64_t)GetTickCount64();
#else
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
  return (uint64_t)ts.tv_sec * 1000ull + (uint64_t)(ts.tv_nsec / 1000000);
#endif
}
