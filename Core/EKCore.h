// C interface to the typing engine (dictionary, correction, swipe, input composers).
// Everything here is plain C so Swift can call it through the bridging header.
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct EKEngine EKEngine;

EKEngine *ek_new(void);
void ek_free(EKEngine *e);

/// Word list (one word per line, most frequent first) plus optional context/typo files. Returns the word count.
int ek_load_dict(EKEngine *e, const char *words, const char *bigrams, const char *trigrams, const char *typos);
/// Learned words, "word\tcount\n". Replaces the previous set.
void ek_set_user_words(EKEngine *e, const char *tsv);
/// Learned pairs, "previous word\tcount\n". Replaces the previous set.
void ek_set_user_pairs(EKEngine *e, const char *tsv);
/// Letter keys in key units (x = column, y = row); used to price typing slips.
void ek_set_layout(EKEngine *e, const uint32_t *labels, const float *x, const float *y, int n);

int ek_known(EKEngine *e, const char *word);
/// Suggestions separated by '\n'. An empty word asks for next-word predictions. Returns how many were written.
int ek_suggest(EKEngine *e, const char *word, const char *prev, const char *prev2,
               const float *touches, int touchCount, int limit, char *out, int cap);
/// Autocorrection for a finished word. strength: 0 safe, 1 normal. touches = dx,dy per letter (key units) or NULL.
int ek_correct(EKEngine *e, const char *word, const char *prev, const char *prev2, int strength,
               const float *touches, int touchCount, char *out, int cap);

/// Neural swipe model. Returns 1 when loaded.
int ek_load_swipe(EKEngine *e, const char *path);
/// Decode a swipe. Key centres and the trace share one coordinate space (points); times in milliseconds.
int ek_swipe(EKEngine *e, const uint32_t *labels, const float *cx, const float *cy, int keys, float keyWidth,
             const float *xs, const float *ys, const double *ts, int points,
             const char *prev, const char *prev2, int limit, char *out, int cap);

/// Input composers: "HANGUL", "TELEX", "ETHIOPIC", "BANGLA_PHONETIC", "KANA", "PINYIN".
void ek_compose(const char *kind, const char *raw, char *out, int cap);
int ek_load_cjk(EKEngine *e, const char *kind, const char *path);
/// Candidates as "text\tconsumed\n"; consumed counts typed letters covered by the candidate.
int ek_cjk_candidates(EKEngine *e, const char *kind, const char *raw, int limit, char *out, int cap);

#ifdef __cplusplus
}
#endif
