#include <dlfcn.h>
#include <pthread.h>

extern "C" {

typedef struct _FcPattern FcPattern;
typedef unsigned char FcChar8;

enum {
  kFcResultMatch = 0,
  kFcResultNoMatch = 1,
  kFcResultTypeMismatch = 2,
  kFcResultNoId = 3,
};

using FcPatternGetStringFn = int (*)(const FcPattern* p,
                                     const char* object,
                                     int n,
                                     FcChar8** s);

static FcPatternGetStringFn g_real_fc_pattern_get_string = nullptr;
static pthread_once_t g_fc_resolve_once = PTHREAD_ONCE_INIT;

static void ResolveRealFcPatternGetString() {
  g_real_fc_pattern_get_string = reinterpret_cast<FcPatternGetStringFn>(
      dlsym(RTLD_NEXT, "FcPatternGetString"));
}

// Work around upstream Flutter 3.50.x / Skia `SkFontMgr_fontconfig` bug where
// all four `FcPatternGetString` enumeration loops only break on `FcResultNoId`
// (3) and ignore `FcResultNoMatch` (1), causing 65,536+ redundant Fontconfig
// lookups per font pattern missing a queried property (~8-10s single-core CPU
// freeze on Linux startup before frame 1 can paint).
//
// Semantics safety:
// - For `n == 0`, return the real `libfontconfig` result untouched (preserving
//   `FcResultNoMatch` for callers that test whether a property exists).
// - For `n > 0`, if a property does not exist on `p` (`FcResultNoMatch`), no
//   element at index `n >= 1` can ever exist; mapping non-match, non-type-
//   mismatch errors to `FcResultNoId` stops the broken Skia loop at `n == 1`
//   (2 calls instead of 65,536+) while preserving mixed-type list iteration
//   (`FcResultTypeMismatch`).
__attribute__((visibility("default"), used)) int FcPatternGetString(
    const FcPattern* p,
    const char* object,
    int n,
    FcChar8** s) {
  pthread_once(&g_fc_resolve_once, ResolveRealFcPatternGetString);
  if (g_real_fc_pattern_get_string == nullptr) {
    return kFcResultNoId;
  }
  const int res = g_real_fc_pattern_get_string(p, object, n, s);
  if (n > 0 && res != kFcResultMatch && res != kFcResultTypeMismatch) {
    return kFcResultNoId;
  }
  return res;
}

}  // extern "C"
