// Dictionary, suggestions, autocorrection and swipe decoding.
// Cost model (all in nats): slip cost + word rarity - context, ported from WordPredictor.kt / NeuralSwipe.kt.
#include "EKCore.h"
#include "ek_cjk.hpp"
#include "ek_text.hpp"
#include "swipekb/swipe_net.hpp"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <fcntl.h>
#include <fstream>
#include <memory>
#include <mutex>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <unordered_map>
#include <unordered_set>

using namespace ek;

namespace {
constexpr float kInf = 1e9f;
constexpr float subFar = 6.4f, subNear = 2.8f, subSound = 4.f, subAccent = .9f, subMin = .25f;
constexpr float delC = 6.f, delDouble = 3.4f, delNear = 5.f, insC = 3.5f, insDouble = 2.f, swapC = 3.2f;
constexpr float sigmaX = .33f, sigmaY = .25f, lmScale = 1.12f, lmK = 20.f;
constexpr float keepNormal = 9.45f, keepSafe = 7.8f, keepPerChar = .58f, ctxWeight = .95f, ctxCap = 6.25f;

float rarity(int rank) { return lmScale * std::log(1.f + rank / lmK); }

/// Memory-mapped, byte-sorted "key word/cost word/cost" file. Clean pages do not count against the extension's memory limit.
struct ContextFile {
    const char *data = nullptr; size_t size = 0;
    ~ContextFile() { close(); }
    void close() { if (data) munmap(const_cast<char *>(data), size); data = nullptr; size = 0; }
    void open(const char *path) {
        close();
        if (!path || !*path) return;
        int fd = ::open(path, O_RDONLY);
        if (fd < 0) return;
        struct stat st{};
        if (fstat(fd, &st) == 0 && st.st_size > 0) {
            void *p = mmap(nullptr, size_t(st.st_size), PROT_READ, MAP_PRIVATE, fd, 0);
            if (p != MAP_FAILED) { data = static_cast<const char *>(p); size = size_t(st.st_size); }
        }
        ::close(fd);
    }
    using Row = std::vector<std::pair<std::string, float>>;
    Row row(std::string key) const {
        Row out;
        if (!data || key.empty()) return out;
        key += ' ';
        size_t lo = 0, hi = size;
        while (lo < hi) {
            size_t st = (lo + hi) / 2;
            while (st > lo && data[st - 1] != '\n') --st;
            size_t i = 0;
            while (i < key.size() && st + i < hi && data[st + i] == key[i]) ++i;
            if (i < key.size() && st + i < hi && static_cast<unsigned char>(data[st + i]) > static_cast<unsigned char>(key[i])) { hi = st; continue; }
            size_t en = st + i;
            while (en < hi && data[en] != '\n') ++en;
            if (i == key.size()) {
                size_t p = st + i;
                while (p < en) {
                    size_t q = p;
                    while (q < en && data[q] != ' ') ++q;
                    std::string_view t(data + p, q - p);
                    size_t sl = t.rfind('/');
                    if (sl != std::string_view::npos && sl > 0)
                        out.emplace_back(std::string(t.substr(0, sl)), float(std::atoi(std::string(t.substr(sl + 1)).c_str())) / 2.f);
                    p = q + 1;
                }
                return out;
            }
            lo = en + 1;
        }
        return out;
    }
};

struct Dict {
    std::vector<char32_t> pool;
    std::vector<uint32_t> off;       // rank -> start; off[n] = end
    std::vector<uint32_t> sorted;    // ranks in lexical order
    int size() const { return off.empty() ? 0 : int(off.size()) - 1; }
    std::u32string_view word(int r) const { return {pool.data() + off[r], off[r + 1] - off[r]}; }
    int lowerBound(std::u32string_view k) const {
        return int(std::lower_bound(sorted.begin(), sorted.end(), k, [&](uint32_t r, std::u32string_view v) { return word(int(r)) < v; }) - sorted.begin());
    }
    int rank(std::u32string_view w) const {
        int i = lowerBound(w);
        return i < int(sorted.size()) && word(int(sorted[i])) == w ? int(sorted[i]) : -1;
    }
    int load(const char *path) {
        pool.clear(); off.clear(); sorted.clear();
        std::ifstream f(path ? path : "");
        std::string l;
        std::unordered_set<std::string> seen;
        while (std::getline(f, l)) {
            while (!l.empty() && (l.back() == '\r' || l.back() == ' ')) l.pop_back();
            if (l.empty() || !seen.insert(l).second) continue;
            U w = lowered(dec(l));
            off.push_back(uint32_t(pool.size()));
            pool.insert(pool.end(), w.begin(), w.end());
        }
        int n = int(off.size());
        off.push_back(uint32_t(pool.size()));
        pool.shrink_to_fit(); off.shrink_to_fit();
        sorted.resize(n);
        for (int i = 0; i < n; ++i) sorted[i] = i;
        std::sort(sorted.begin(), sorted.end(), [&](uint32_t a, uint32_t b) { return word(int(a)) < word(int(b)); });
        return n;
    }
};

/// Letters of the swipe lexicon as a compact first-child / next-sibling tree.
struct Trie {
    struct Node { char32_t ch; int child = -1, next = -1, word = -1; float best = kInf; };
    std::vector<Node> n;
    std::unordered_multimap<int, int> extra;   // node -> further words with the same key path
    std::vector<int> buckets;
    int child(int i, char32_t c) const { for (int k = n[i].child; k >= 0; k = n[k].next) if (n[k].ch == c) return k; return -1; }
    int extend(int i, char32_t c) {
        int k = child(i, c);
        if (k >= 0) return k;
        k = int(n.size()); n.push_back({c}); n[k].next = n[i].child; n[i].child = k;
        return k;
    }
};

struct Key { float x, y; };
bool soundAlike(char32_t a, char32_t b) {
    static const char32_t *P[] = {U"ао", U"еи", U"ея", U"иы", U"еэ", U"юу", U"шщ", U"ьъ", U"зс", U"дт", U"бп", U"вф", U"гк", U"жш", U"цс", U"ия",
                                  U"ae", U"ei", U"io", U"ou", U"ua", U"ai", U"eo", U"yi", U"ck", U"cs", U"sz", U"sc"};
    for (auto p : P) if ((p[0] == a && p[1] == b) || (p[0] == b && p[1] == a)) return true;
    return false;
}
}

struct EKEngine {
    std::mutex m;
    Dict d;
    ContextFile bi, tri;
    std::unordered_map<std::string, std::string> typos;
    std::unordered_map<U, int> user;
    std::unordered_map<std::string, int> pairs;
    std::unordered_map<char32_t, Key> keys;
    std::unique_ptr<swipekb::SwipeNet> net;
    std::unique_ptr<Trie> trie;
    std::u32string trieKeys;
    CjkDict cjk;

    struct Ctx {
        std::string prev;
        std::unordered_map<std::string, float> bi, tri;
        std::vector<std::string> next;   // best continuations, most likely first
    };
    Ctx context(const char *p, const char *p2) const {
        Ctx c;
        c.prev = enc(lowered(dec(p ? p : "")));
        std::string q = enc(lowered(dec(p2 ? p2 : "")));
        if (c.prev.empty()) return c;
        if (!q.empty()) for (auto &r : tri.row(q + " " + c.prev)) { c.tri.emplace(r.first, r.second); c.next.push_back(r.first); }
        for (auto &r : bi.row(c.prev)) { c.bi.emplace(r.first, r.second); c.next.push_back(r.first); }
        return c;
    }
    float bonus(const Ctx &c, const std::string &w) const {
        if (c.prev.empty()) return 0;
        float b = 0;
        auto u = pairs.find(c.prev + " " + w);
        if (u != pairs.end()) b += std::min(2.6f, .95f + .6f * std::log(1.f + u->second));
        auto i = c.bi.find(w); auto t = c.tri.find(w);
        float bb = i != c.bi.end() ? std::max(.2f, ctxWeight * (ctxCap - i->second)) : 0;
        float tb = t != c.tri.end() ? std::max(.35f, ctxWeight * 1.32f * (ctxCap - t->second)) : 0;
        return b + (tb > 0 && bb > 0 ? .72f * tb + .28f * bb + .25f : tb > 0 ? tb : bb);
    }
    float userBonus(const U &w) const { auto i = user.find(w); return i == user.end() ? 0 : .8f * std::log(1.f + i->second); }

    bool near(char32_t a, char32_t b) const {
        auto p = keys.find(a), q = keys.find(b);
        return p != keys.end() && q != keys.end() && std::fabs(p->second.y - q->second.y) <= 1.f && std::fabs(p->second.x - q->second.x) <= 1.01f;
    }
    float sub(char32_t a, char32_t b, const float *t) const {
        if (a == b) return 0;
        if (fold(a) == fold(b)) return subAccent;
        float s = soundAlike(a, b) ? subSound : subFar;
        auto p = keys.find(a), q = keys.find(fold(b));
        if (p == keys.end() || q == keys.end()) return s;
        if (t) {
            float x = p->second.x + t[0], y = p->second.y + t[1];
            float dx = (x - q->second.x) / sigmaX, dy = (y - q->second.y) / sigmaY, ox = t[0] / sigmaX, oy = t[1] / sigmaY;
            return std::min(s, std::clamp(.5f * (dx * dx + dy * dy - ox * ox - oy * oy), subMin, subFar));
        }
        return std::min(s, near(a, fold(b)) ? subNear : subFar);
    }
    /// Weighted Damerau-Levenshtein. With `prefix`, returns the cheapest cost of `typed` against a prefix of `w`.
    float edit(const U &typed, std::u32string_view w, float limit, const float *touch, int nt, bool prefix = false) const {
        int n = int(typed.size()), k = int(w.size());
        if (n > 30 || k > 30) return kInf;
        float A[31], B[31], C[31], ins[31];
        float *p2 = A, *p = B, *cur = C;
        p[0] = 0;
        for (int j = 1; j <= k; ++j) {
            ins[j] = j >= 2 && w[j - 2] == w[j - 1] ? insDouble : insC;
            p[j] = p[j - 1] + ins[j];
        }
        float pm = 0;
        for (int i = 1; i <= n; ++i) {
            char32_t a = typed[i - 1];
            const float *t = touch && i - 1 < nt ? touch + 2 * (i - 1) : nullptr;
            float del = i >= 2 && typed[i - 2] == a ? delDouble
                        : (i >= 2 && near(typed[i - 2], a)) || (i < n && near(typed[i], a)) ? delNear : delC;
            cur[0] = p[0] + del;
            float rm = cur[0];
            for (int j = 1; j <= k; ++j) {
                float v = std::min(p[j - 1] + sub(a, w[j - 1], t), std::min(p[j] + del, cur[j - 1] + ins[j]));
                if (i >= 2 && j >= 2 && a == w[j - 2] && typed[i - 2] == w[j - 1]) v = std::min(v, p2[j - 2] + swapC);
                cur[j] = v; rm = std::min(rm, v);
            }
            if (rm > limit && pm > limit) return kInf;
            pm = rm;
            float *x = p2; p2 = p; p = cur; cur = x;
        }
        if (!prefix) return p[k];
        float best = kInf;
        for (int j = 0; j <= k; ++j) best = std::min(best, p[j]);
        return best;
    }
    struct Cand { U w; float score, edit; };

    bool known(const U &w) const { return d.rank(w) >= 0 || user.count(w); }

    std::vector<Cand> corrections(const U &typed, const Ctx &c, const float *t, int nt, float limit) const {
        std::vector<Cand> out;
        int n = int(typed.size());
        for (int r = 0; r < d.size(); ++r) {
            auto w = d.word(r);
            int k = int(w.size());
            if (std::abs(k - n) > (n < 4 ? 1 : 2)) continue;
            // the first letter is almost always right or a neighbour; skip the rest early
            char32_t f = fold(w[0]);
            if (f != fold(typed[0]) && !near(typed[0], f) && !(n > 1 && fold(typed[1]) == f)) continue;
            float lim = limit - rarity(r) + 4.f;
            if (lim <= 0) continue;
            float e = edit(typed, w, lim, t, nt);
            if (e >= kInf) continue;
            U s(w);
            out.push_back({s, e + rarity(r) - bonus(c, enc(s)) - userBonus(s), e});
        }
        for (auto &u : user) {
            if (d.rank(u.first) >= 0 || std::abs(int(u.first.size()) - n) > 2 || u.second < 2) continue;
            float e = edit(typed, u.first, limit, t, nt);
            if (e < kInf) out.push_back({u.first, e + rarity(3000) - bonus(c, enc(u.first)) - userBonus(u.first), e});
        }
        std::sort(out.begin(), out.end(), [](const Cand &a, const Cand &b) { return a.score < b.score; });
        if (out.size() > 12) out.resize(12);
        return out;
    }
};

// ---------------------------------------------------------------- case helpers

static int caseOf(const U &w) {   // 0 lower, 1 Capitalised, 2 ALL CAPS
    int up = 0, let = 0;
    for (auto c : w) { if (lower(c) != c) { ++up; ++let; } else if (upper(c) != c) ++let; }
    if (up >= 2 && up == let) return 2;
    return !w.empty() && lower(w[0]) != w[0] ? 1 : 0;
}
static U withCase(U w, int k) {
    if (k == 2) for (auto &c : w) c = upper(c);
    if (k == 1 && !w.empty()) w[0] = upper(w[0]);
    return w;
}
/// "dell'amcio" -> prefix "dell'", rest "amcio": Italian/French elisions are corrected after the apostrophe.
static size_t elision(const U &w) {
    size_t i = w.rfind(U'\'');
    if (i == U::npos) i = w.rfind(U'’');
    return i != U::npos && i >= 1 && i <= 6 && i + 2 < w.size() ? i + 1 : 0;
}

extern "C" {

EKEngine *ek_new(void) { return new EKEngine(); }
void ek_free(EKEngine *e) { delete e; }

int ek_load_dict(EKEngine *e, const char *words, const char *bigrams, const char *trigrams, const char *typos) {
    std::lock_guard<std::mutex> g(e->m);
    e->trie.reset(); e->typos.clear();
    int n = e->d.load(words);
    e->bi.open(bigrams); e->tri.open(trigrams);
    std::ifstream f(typos ? typos : "");
    std::string l;
    while (std::getline(f, l)) { size_t s = l.find(' '); if (s != std::string::npos) e->typos[l.substr(0, s)] = l.substr(s + 1); }
    return n;
}
void ek_set_user_words(EKEngine *e, const char *tsv) {
    std::lock_guard<std::mutex> g(e->m);
    e->user.clear();   // the swipe tree holds dictionary words only and stays valid
    std::string_view s(tsv ? tsv : "");
    while (!s.empty()) {
        size_t n = s.find('\n'); auto l = s.substr(0, n); size_t t = l.find('\t');
        if (t != std::string_view::npos && t > 0) e->user[lowered(dec(l.substr(0, t)))] = std::atoi(std::string(l.substr(t + 1)).c_str());
        if (n == std::string_view::npos) break;
        s.remove_prefix(n + 1);
    }
}
void ek_set_user_pairs(EKEngine *e, const char *tsv) {
    std::lock_guard<std::mutex> g(e->m);
    e->pairs.clear();
    std::string_view s(tsv ? tsv : "");
    while (!s.empty()) {
        size_t n = s.find('\n'); auto l = s.substr(0, n); size_t t = l.find('\t');
        if (t != std::string_view::npos && t > 0) e->pairs[enc(lowered(dec(l.substr(0, t))))] = std::atoi(std::string(l.substr(t + 1)).c_str());
        if (n == std::string_view::npos) break;
        s.remove_prefix(n + 1);
    }
}
void ek_set_layout(EKEngine *e, const uint32_t *labels, const float *x, const float *y, int n) {
    std::lock_guard<std::mutex> g(e->m);
    e->keys.clear();
    for (int i = 0; i < n; ++i) e->keys[lower(labels[i])] = {x[i], y[i]};
}
int ek_known(EKEngine *e, const char *word) {
    std::lock_guard<std::mutex> g(e->m);
    U w = lowered(dec(word));
    if (e->known(w)) return 1;
    size_t k = elision(w);
    return k && e->known(w.substr(k)) ? 1 : 0;
}

int ek_suggest(EKEngine *e, const char *word, const char *prev, const char *prev2, const float *touches, int nt, int limit, char *out, int cap) {
    std::lock_guard<std::mutex> g(e->m);
    auto c = e->context(prev, prev2);
    U typed = dec(word ? word : "");
    std::vector<std::string> res;
    auto add = [&](const std::string &s) { if (int(res.size()) < limit && !s.empty() && std::find(res.begin(), res.end(), s) == res.end()) res.push_back(s); };
    if (typed.empty()) {
        std::vector<std::pair<float, std::string>> v;
        for (auto &w : c.next) v.push_back({-e->bonus(c, w), w});
        if (!c.prev.empty()) for (auto &p : e->pairs)
            if (p.first.size() > c.prev.size() + 1 && p.first.compare(0, c.prev.size(), c.prev) == 0 && p.first[c.prev.size()] == ' ') {
                std::string w = p.first.substr(c.prev.size() + 1);
                v.push_back({-e->bonus(c, w), w});
            }
        std::stable_sort(v.begin(), v.end(), [](auto &a, auto &b) { return a.first < b.first; });
        for (auto &w : v) add(w.second);
        for (int r = 0; r < e->d.size() && int(res.size()) < limit; ++r) if (e->d.word(r).size() > 1 && enc(U(e->d.word(r))) != c.prev) add(enc(U(e->d.word(r))));
    } else {
        int k = caseOf(typed);
        U low = lowered(typed), head;
        if (size_t cut = elision(low); cut && !e->known(low)) {
            head = typed.substr(0, cut); low = low.substr(cut); k = caseOf(typed.substr(cut));
            touches = nullptr;
        }
        std::vector<EKEngine::Cand> v;
        auto ty = e->typos.find(enc(low));
        if (ty != e->typos.end()) v.push_back({dec(ty->second), -4, 0});
        // completions: every word that starts with what was typed
        for (int i = e->d.lowerBound(low); i < int(e->d.sorted.size()); ++i) {
            int r = int(e->d.sorted[i]); auto w = e->d.word(r);
            if (w.substr(0, low.size()) != low) break;
            U s(w);
            float extra = w.size() == low.size() ? -.4f : 1.1f + .12f * float(w.size() - low.size());
            v.push_back({s, extra + rarity(r) - e->bonus(c, enc(s)) - e->userBonus(s), 0});
        }
        for (auto &u : e->user) if (e->d.rank(u.first) < 0 && u.first.size() >= low.size() && u.first.compare(0, low.size(), low) == 0)
            v.push_back({u.first, 1.f + rarity(3000) - e->bonus(c, enc(u.first)) - e->userBonus(u.first), 0});
        if (low.size() >= 2) for (auto &x : e->corrections(low, c, touches, nt, 12.f)) v.push_back({x.w, x.score + .8f, x.edit});
        // completions of a mistyped or unaccented start ("citt" / "perc" are exact; "xiao" -> "ciao...")
        if (low.size() >= 3) for (int r = 0; r < std::min(e->d.size(), 9000); ++r) {
            auto w = e->d.word(r);
            if (w.size() <= low.size() || w.substr(0, low.size()) == low) continue;
            if (fold(w[0]) != fold(low[0]) && !e->near(low[0], fold(w[0]))) continue;
            float ed = e->edit(low, w.substr(0, std::min(w.size(), low.size() + 1)), 5.f, touches, nt, true);
            if (ed <= 5.f) { U s(w); v.push_back({s, ed + 2.2f + rarity(r) - e->bonus(c, enc(s)), ed}); }
        }
        std::sort(v.begin(), v.end(), [](auto &a, auto &b) { return a.score < b.score; });
        for (auto &x : v) add(enc(head) + enc(withCase(x.w, k)));
    }
    std::string s;
    for (auto &r : res) { s += r; s += '\n'; }
    copyOut(s, out, cap);
    return int(res.size());
}

int ek_correct(EKEngine *e, const char *word, const char *prev, const char *prev2, int strength, const float *touches, int nt, char *out, int cap) {
    std::lock_guard<std::mutex> g(e->m);
    if (cap > 0) out[0] = 0;
    U typed = dec(word ? word : "");
    if (typed.empty() || typed.size() > 24 || e->d.size() < 500) return 0;
    for (auto ch : typed) if ((ch >= '0' && ch <= '9') || ch == '@' || ch == '/' || ch == '_') return 0;
    U low = lowered(typed), head;
    auto hit = [&](const std::string &fix, const U &src) {
        copyOut(enc(head) + enc(withCase(dec(fix), caseOf(src))), out, cap);
        return 1;
    };
    auto ty = e->typos.find(enc(low));
    if (ty != e->typos.end() && !e->user.count(low)) return hit(ty->second, typed);
    if (e->known(low)) return 0;
    int k = caseOf(typed);
    // camelCase and ALL CAPS abbreviations are left alone
    if (k == 2 || (k == 0 && low != typed)) return 0;
    for (size_t i = 1; i < typed.size(); ++i) if (lower(typed[i]) != typed[i] && k != 2) return 0;
    if (size_t cut = elision(low)) {
        head = typed.substr(0, cut); typed = typed.substr(cut); low = low.substr(cut); touches = nullptr;
        if (e->known(low)) return 0;
        ty = e->typos.find(enc(low));
        if (ty != e->typos.end()) return hit(ty->second, typed);
    }
    if (low.size() < 2) return 0;
    auto c = e->context(prev, prev2);
    float keep = (strength ? keepNormal : keepSafe) + keepPerChar * float(std::max(0, int(low.size()) - 4));
    auto v = e->corrections(low, c, touches, nt, keep + 4.f);
    if (v.empty() || v[0].score > keep) return 0;
    if (!strength && v.size() > 1 && v[1].score - v[0].score < 1.f) return 0;
    if (low.size() <= 3 && v[0].edit > 3.6f) return 0;
    // an unfinished longer word is more likely than a slip: do not "fix" it into something shorter
    return hit(enc(v[0].w), typed);
}

// ---------------------------------------------------------------- swipe

int ek_load_swipe(EKEngine *e, const char *path) {
    std::ifstream f(path ? path : "", std::ios::binary);
    std::vector<uint8_t> b((std::istreambuf_iterator<char>(f)), {});
    auto n = std::make_unique<swipekb::SwipeNet>();
    if (b.empty() || !n->loadBytes(b)) return 0;
    std::lock_guard<std::mutex> g(e->m);
    e->net = std::move(n);
    return 1;
}

static float addLog(float a, float b) {
    if (a <= -1e18f) return b;
    if (b <= -1e18f) return a;
    float hi = std::max(a, b), d = std::min(a, b) - hi;
    return d < -18.f ? hi : hi + std::log1p(std::exp(d));
}

static void buildTrie(EKEngine *e, const std::u32string &keys) {
    if (e->trie && e->trieKeys == keys) return;
    auto t = std::make_unique<Trie>();
    t->n.push_back({0});
    auto mapped = [&](char32_t c) -> char32_t {
        if (keys.find(c) != U::npos) return c;
        char32_t f = c == U'ъ' ? U'ь' : c == U'ї' || c == U'і' ? U'и' : c == U'є' ? U'е' : c == U'ґ' ? U'г' : c == U'ў' ? U'у' : fold(c);
        return keys.find(f) != U::npos ? f : 0;
    };
    auto add = [&](std::u32string_view w, int id, float cost) {
        int node = 0, len = 0; char32_t last = 0;
        for (char32_t c : w) {
            if (c == '\'' || c == '-' || c == U'’') continue;
            char32_t m = mapped(c);
            if (!m) return;
            if (m == last) continue;
            last = m; node = t->extend(node, m); ++len;
            t->n[node].best = std::min(t->n[node].best, cost);
        }
        if (len < 2) return;
        if (t->n[node].word < 0) t->n[node].word = id; else t->extra.emplace(node, id);
    };
    for (int r = 0; r < e->d.size(); ++r) add(e->d.word(r), r, std::log(1.f + r / lmK));
    t->n.shrink_to_fit();
    e->trie = std::move(t); e->trieKeys = keys;
}

int ek_swipe(EKEngine *e, const uint32_t *labels, const float *cx, const float *cy, int nk, float kw, const float *xs, const float *ys,
             const double *ts, int np, const char *prev, const char *prev2, int limit, char *out, int cap) {
    std::lock_guard<std::mutex> g(e->m);
    if (cap > 0) out[0] = 0;
    if (!e->net || !e->net->ready() || nk < 8 || np < 3 || e->d.size() < 500) return 0;
    // key pitch: median horizontal neighbour distance and row distance
    float pitchY = kInf;
    for (int i = 1; i < nk; ++i) { float dy = std::fabs(cy[i] - cy[0]); if (dy > kw * .4f) pitchY = std::min(pitchY, dy); }
    if (pitchY >= kInf) pitchY = kw * 1.4f;
    float hw = std::max(kw * .5f, 1.f), hh = std::max(pitchY * .45f, kw * .45f);
    float x0 = kInf, x1 = -kInf, y0 = kInf, y1 = -kInf;
    for (int i = 0; i < nk; ++i) { x0 = std::min(x0, cx[i] - hw); x1 = std::max(x1, cx[i] + hw); y0 = std::min(y0, cy[i] - hh); y1 = std::max(y1, cy[i] + hh); }
    float w = std::max(1.f, x1 - x0), h = std::max(1.f, y1 - y0);
    std::vector<swipekb::SwipeKey> sk; U keyset;
    std::unordered_map<char32_t, std::pair<float, float>> pos;
    for (int i = 0; i < nk; ++i) {
        sk.push_back({char32_t(labels[i]), (cx[i] - x0) / w, (cy[i] - y0) / h, hw / w, hh / h});
        keyset += char32_t(labels[i]); pos[labels[i]] = {cx[i], cy[i]};
    }
    std::vector<swipekb::SwipePoint> tr;
    for (int i = 0; i < np; ++i) tr.push_back({(xs[i] - x0) / w, (ys[i] - y0) / h, ts ? ts[i] - ts[0] : i * 8.0});
    swipekb::SwipeLayout layout(sk);
    swipekb::SwipeInput in;
    std::vector<float> lp;
    if (!e->net->buildInput(tr, layout, h / w, in) || !e->net->forward(in, lp)) return 0;
    U sortedKeys = keyset; std::sort(sortedKeys.begin(), sortedKeys.end());
    buildTrie(e, sortedKeys);
    const Trie &t = *e->trie;

    // CTC prefix beam search restricted to dictionary prefixes
    struct B { int node; char32_t last; float blank, letter, total, rank; };
    std::vector<B> beam{{0, 0, 0.f, -1e20f, 0.f, 0.f}}, next;
    int stride = nk + 1, steps = int(lp.size()) / stride;
    std::unordered_map<int, int> stay;
    for (int s = 0; s < steps; ++s) {
        const float *row = lp.data() + s * stride;
        std::vector<int> top(nk);
        for (int i = 0; i < nk; ++i) top[i] = i;
        int kTop = std::min(10, nk);
        std::partial_sort(top.begin(), top.begin() + kTop, top.end(), [&](int a, int b) { return row[a + 1] > row[b + 1]; });
        next.clear(); stay.clear();
        for (auto &b : beam) { stay[b.node] = int(next.size()); next.push_back({b.node, b.last, b.total + row[0], -1e20f, 0, 0}); }
        for (size_t i = 0; i < beam.size(); ++i) {
            const B b = beam[i];
            for (int k = 0; k < kTop; ++k) {
                float p = row[top[k] + 1];
                if (p < -12.f) break;
                char32_t ch = labels[top[k]];
                if (ch == b.last && b.letter > -1e18f) next[i].letter = addLog(next[i].letter, b.letter + p);
                int c = t.child(b.node, ch);
                if (c < 0) continue;
                float src = ch == b.last ? b.blank : b.total;
                if (src <= -1e18f) continue;
                auto it = stay.find(c);
                if (it != stay.end()) next[it->second].letter = addLog(next[it->second].letter, src + p);
                else next.push_back({c, ch, -1e20f, src + p, 0, 0});
            }
        }
        for (auto &b : next) { b.total = addLog(b.blank, b.letter); b.rank = b.total - .15f * std::min(12.f, t.n[b.node].best); }
        if (next.size() > 120) {
            std::nth_element(next.begin(), next.begin() + 120, next.end(), [](const B &a, const B &b) { return a.rank > b.rank; });
            next.resize(120);
        }
        beam.swap(next);
    }
    auto c = e->context(prev, prev2);
    auto anchor = [&](char32_t ch, float x, float y, bool end) {
        auto it = pos.find(ch);
        if (it == pos.end()) it = pos.find(fold(ch));
        if (it == pos.end()) return 0.f;
        float dd = std::hypot((it->second.first - x) / kw, (it->second.second - y) / pitchY), r = end ? 2.4f : 1.6f;
        return dd <= r ? 0.f : (dd - r) * (end ? .75f : 1.4f);
    };
    std::vector<std::pair<float, U>> v;
    auto consider = [&](int id, float ac) {
        U word(e->d.word(id));
        float pr = std::log(1.f + id / lmK);
        v.push_back({ac - .5f * pr + .9f * std::min(4.5f, e->bonus(c, enc(word))) + .3f * e->userBonus(word)
                     - anchor(word.front(), xs[0], ys[0], false) - anchor(word.back(), xs[np - 1], ys[np - 1], true), word});
    };
    for (auto &b : beam) {
        if (t.n[b.node].word < 0) continue;
        consider(t.n[b.node].word, b.total);
        auto r = t.extra.equal_range(b.node);
        for (auto i = r.first; i != r.second; ++i) consider(i->second, b.total);
    }
    std::sort(v.begin(), v.end(), [](auto &a, auto &b) { return a.first > b.first; });
    std::string s; int n = 0;
    for (auto &x : v) { if (n >= limit) break; s += enc(x.second); s += '\n'; ++n; }
    copyOut(s, out, cap);
    return n;
}

// ---------------------------------------------------------------- composers

void ek_compose(const char *kind, const char *raw, char *out, int cap) { copyOut(enc(composeText(kind ? kind : "", dec(raw ? raw : ""))), out, cap); }
int ek_load_cjk(EKEngine *e, const char *kind, const char *path) {
    std::lock_guard<std::mutex> g(e->m);
    return e->cjk.load(kind ? kind : "", path ? path : "");
}
int ek_cjk_candidates(EKEngine *e, const char *kind, const char *raw, int limit, char *out, int cap) {
    std::lock_guard<std::mutex> g(e->m);
    auto v = e->cjk.candidates(kind ? kind : "", raw ? raw : "");
    std::string s; int n = 0;
    for (auto &x : v) { if (n >= limit) break; s += x.text + "\t" + std::to_string(x.consumed) + "\n"; ++n; }
    copyOut(s, out, cap);
    return n;
}
}
