/* Android stub for the prebuilt host `libbacktrace.a` that moon links into
 * every native executable. The real archive ships x86-64 objects only; its
 * sources are not part of the moon toolchain.
 *
 * moon's own runtime/backtrace.c (compiled into libruntime.a from source)
 * guards every use with `if (state)`, so a NULL state from
 * backtrace_create_state disables symbolization gracefully: panics still
 * print and abort, only the symbolic frame names are lost.
 *
 * C links by symbol name, so generic signatures satisfy every reference.
 * M3 may replace this with a vendored libbacktrace rebuild.
 */
#include <stddef.h>

void *backtrace_create_state(const char *f, int t, void *e, void *d) {
  (void)f; (void)t; (void)e; (void)d;
  return NULL;
}
int backtrace_full(void *s, int k, void *c, void *e, void *d) {
  (void)s; (void)k; (void)c; (void)e; (void)d;
  return 0;
}
int backtrace_simple(void *s, int k, void *c, void *e, void *d) {
  (void)s; (void)k; (void)c; (void)e; (void)d;
  return 0;
}
int backtrace_pcinfo(void *s, unsigned long pc, void *c, void *e, void *d) {
  (void)s; (void)pc; (void)c; (void)e; (void)d;
  return 0;
}
int backtrace_syminfo(void *s, unsigned long a, void *c, void *e, void *d) {
  (void)s; (void)a; (void)c; (void)e; (void)d;
  return 0;
}
void backtrace_print(void *s, int k, void *f) { (void)s; (void)k; (void)f; }
void backtrace_close(void *s) { (void)s; }
int backtrace_open(const char *f, void *e, void *d) {
  (void)f; (void)e; (void)d;
  return -1;
}
int backtrace_initialize(void *s, const char *f, int fd, void *e, void *d, void *fn) {
  (void)s; (void)f; (void)fd; (void)e; (void)d; (void)fn;
  return 0;
}
int backtrace_dwarf_add(void *s, unsigned long a, void *b, size_t c, void *d,
                        size_t e, void *f, size_t g, void *h, size_t i,
                        void *j, void *k, void *l) {
  (void)s; (void)a; (void)b; (void)c; (void)d; (void)e; (void)f;
  (void)g; (void)h; (void)i; (void)j; (void)k; (void)l;
  return 0;
}
void backtrace_qsort(void *b, size_t n, size_t s, void *c) {
  (void)b; (void)n; (void)s; (void)c;
}
void backtrace_syminfo_to_full_callback(void *d, unsigned long pc, const char *f,
                                        int l, const char *fn) {
  (void)d; (void)pc; (void)f; (void)l; (void)fn;
}
void backtrace_syminfo_to_full_error_callback(void *d, const char *m, int e) {
  (void)d; (void)m; (void)e;
}
void *backtrace_alloc(void *s, size_t n, void *e, void *d) {
  (void)s; (void)n; (void)e; (void)d;
  return NULL;
}
void backtrace_free(void *s, void *p, size_t n, void *e, void *d) {
  (void)s; (void)p; (void)n; (void)e; (void)d;
}
int backtrace_get_view(void *s, int fd, unsigned long off, size_t n, void *e,
                       void *d, void *v) {
  (void)s; (void)fd; (void)off; (void)n; (void)e; (void)d; (void)v;
  return 0;
}
void backtrace_release_view(void *s, void *v, void *e, void *d) {
  (void)s; (void)v; (void)e; (void)d;
}
int backtrace_uncompress_lzma(void *s, const unsigned char *in, size_t ins,
                              unsigned char *out, size_t outs, void *e, void *d) {
  (void)s; (void)in; (void)ins; (void)out; (void)outs; (void)e; (void)d;
  return 0;
}
int backtrace_uncompress_zdebug(void *s, const unsigned char *in, size_t ins,
                                unsigned char *out, size_t outs, void *e, void *d) {
  (void)s; (void)in; (void)ins; (void)out; (void)outs; (void)e; (void)d;
  return 0;
}
int backtrace_uncompress_zstd(void *s, const unsigned char *in, size_t ins,
                              unsigned char *out, size_t outs, void *e, void *d) {
  (void)s; (void)in; (void)ins; (void)out; (void)outs; (void)e; (void)d;
  return 0;
}
int backtrace_vector_grow(void *s, size_t n, void *e, void *d, void *v) {
  (void)s; (void)n; (void)e; (void)d; (void)v;
  return 0;
}
int backtrace_vector_finish(void *s, void *v, void *e, void *d) {
  (void)s; (void)v; (void)e; (void)d;
  return 0;
}
int backtrace_vector_release(void *s, void *v, void *e, void *d) {
  (void)s; (void)v; (void)e; (void)d;
  return 0;
}