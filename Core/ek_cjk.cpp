#include "ek_cjk.hpp"

#include <algorithm>
#include <climits>
#include <cmath>
#include <fstream>
#include <map>
#include <set>
#include <unordered_map>
#include <unordered_set>

namespace ek {
static bool in(char32_t c, const char32_t *s) { for (; *s; ++s) if (*s == c) return true; return false; }
static int idx(const U &s, char32_t c) { auto p = s.find(c); return p == U::npos ? -1 : int(p); }

// ---------------------------------------------------------------- Hangul (2-beolsik)
static U hangul(const U &raw) {
    static const U CHO = U"ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ", JUNG = U"ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ",
                   JONG = U"_ㄱㄲㄳㄴㄵㄶㄷㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅄㅅㅆㅇㅈㅊㅋㅌㅍㅎ";
    static const std::map<U, char32_t> VP = {{U"ㅗㅏ", U'ㅘ'}, {U"ㅗㅐ", U'ㅙ'}, {U"ㅗㅣ", U'ㅚ'}, {U"ㅜㅓ", U'ㅝ'}, {U"ㅜㅔ", U'ㅞ'}, {U"ㅜㅣ", U'ㅟ'}, {U"ㅡㅣ", U'ㅢ'}};
    static const std::map<U, char32_t> FP = {{U"ㄱㅅ", U'ㄳ'}, {U"ㄴㅈ", U'ㄵ'}, {U"ㄴㅎ", U'ㄶ'}, {U"ㄹㄱ", U'ㄺ'}, {U"ㄹㅁ", U'ㄻ'}, {U"ㄹㅂ", U'ㄼ'},
                                             {U"ㄹㅅ", U'ㄽ'}, {U"ㄹㅌ", U'ㄾ'}, {U"ㄹㅍ", U'ㄿ'}, {U"ㄹㅎ", U'ㅀ'}, {U"ㅂㅅ", U'ㅄ'}};
    U out; int l = -1, v = -1, t = 0;
    auto flush = [&] {
        if (l >= 0 && v >= 0) out += char32_t(0xAC00 + (l * 21 + v) * 28 + t);
        else if (l >= 0) out += CHO[l];
        else if (v >= 0) out += JUNG[v];
        l = v = -1; t = 0;
    };
    for (char32_t c : raw) {
        if (c < U'ㄱ' || c > U'ㅣ') { flush(); out += c; continue; }
        int ci = idx(CHO, c), vi = idx(JUNG, c);
        if (vi < 0) {
            if (v < 0 || l < 0) { flush(); l = ci; }
            else if (t == 0) { int ti = idx(JONG, c); if (ti > 0) t = ti; else { flush(); l = ci; } }
            else { auto p = FP.find(U{JONG[t], c}); if (p != FP.end()) t = idx(JONG, p->second); else { flush(); l = ci; } }
        } else if (v < 0) v = vi;
        else if (t == 0) { auto p = VP.find(U{JUNG[v], c}); if (p != VP.end()) v = idx(JUNG, p->second); else { flush(); v = vi; } }
        else {
            char32_t fin = JONG[t], moved = fin; t = 0;
            for (auto &p : FP) if (p.second == fin) { t = idx(JONG, p.first[0]); moved = p.first[1]; }
            flush(); l = idx(CHO, moved); v = vi;
        }
    }
    flush();
    return out;
}

// ---------------------------------------------------------------- Telex (Vietnamese)
struct Telex {
    const U BASE = U"aăâeêioôơuưy";
    const U TONES[6] = {U"aăâeêioôơuưy", U"áắấéếíóốớúứý", U"àằầèềìòồờùừỳ", U"ảẳẩẻểỉỏổởủửỷ", U"ãẵẫẽễĩõỗỡũữỹ", U"ạặậẹệịọộợụựỵ"};
    U w;
    std::pair<char32_t, int> split(char32_t c) const {
        char32_t lo = lower(c);
        for (int t = 0; t < 6; ++t) { int i = idx(TONES[t], lo); if (i >= 0) return {BASE[i], t}; }
        return {lo, -1};
    }
    char32_t with(char32_t b, int t, bool up) const { int i = idx(BASE, b); char32_t c = i < 0 || t <= 0 ? b : TONES[t][i]; return up ? upper(c) : c; }
    bool isUp(int i) const { return lower(w[i]) != w[i]; }
    bool vowel(char32_t c) const { return idx(BASE, split(c).first) >= 0; }
    bool cluster(int &a, int &b) const {
        int st = 0;
        if (w.size() > 2) { char32_t c0 = lower(w[0]), c1 = split(w[1]).first; if (((c0 == 'q' && c1 == 'u') || (c0 == 'g' && c1 == 'i')) && vowel(w[2])) st = 2; }
        int e = int(w.size()) - 1;
        while (e >= st && !vowel(w[e])) --e;
        if (e < st) return false;
        a = e; while (a - 1 >= st && vowel(w[a - 1])) --a;
        b = e; return true;
    }
    bool coda(int b) const {
        static const std::set<U> OK = {U"", U"c", U"ch", U"m", U"n", U"ng", U"nh", U"p", U"t"};
        return OK.count(lowered(w.substr(b + 1))) > 0;
    }
    void set(int i, char32_t b) { w[i] = with(b, std::max(0, split(w[i]).second), isUp(i)); }
    std::pair<int, int> tone() const { for (int i = 0; i < int(w.size()); ++i) { int t = split(w[i]).second; if (t > 0) return {i, t}; } return {-1, 0}; }
    int place() const {
        int a, b; if (!cluster(a, b)) return -1;
        for (int i = a; i <= b; ++i) { char32_t c = split(w[i]).first; if (in(c, U"ăâêô")) return i; }
        for (int i = b; i >= a; --i) if (split(w[i]).first == U'ơ') return i;
        for (int i = a; i <= b; ++i) if (split(w[i]).first == U'ư') return i;
        int n = b - a + 1;
        return n == 1 ? a : b < int(w.size()) - 1 ? b : n >= 3 ? a + 1 : a;
    }
    void fix() {
        auto [i, t] = tone(); if (i < 0) return;
        int p = place(); if (p < 0 || p == i) return;
        w[i] = with(split(w[i]).first, 0, isUp(i)); w[p] = with(split(w[p]).first, t, isUp(p));
    }
    U run(const U &raw) {
        std::set<int> alone, toneOff; std::vector<int> lastW; bool wOff = false, dOff = false; std::set<char32_t> circOff;
        for (char32_t ch : raw) {
            char32_t lo = lower(ch); bool up = lo != ch; int a, b; bool has = cluster(a, b), ok = has && coda(b);
            if (lo == 'w') {
                if (!wOff && ok) {
                    auto B = [&](int i) { return split(w[i]).first; };
                    std::vector<int> hit;
                    for (int i = a; i < b && hit.empty(); ++i) if (B(i) == 'u' && B(i + 1) == 'o') { set(i, U'ư'); set(i + 1, U'ơ'); hit = {i, i + 1}; }
                    for (int i = a; i < b && hit.empty(); ++i) if (B(i) == U'ư' && B(i + 1) == 'o') { set(i + 1, U'ơ'); hit = {i + 1}; }
                    for (int i = a; i < b && hit.empty(); ++i) if (B(i) == 'o' && B(i + 1) == 'a') { set(i + 1, U'ă'); hit = {i + 1}; }
                    for (int i = a; i < b && hit.empty(); ++i) if (B(i) == 'u' && in(B(i + 1), U"aiu")) { set(i, U'ư'); hit = {i}; }
                    for (int i = b; i >= a && hit.empty(); --i) { char32_t r = B(i) == 'a' ? U'ă' : B(i) == 'o' ? U'ơ' : B(i) == 'u' ? U'ư' : 0; if (r) { set(i, r); hit = {i}; } }
                    if (!hit.empty()) { lastW = hit; fix(); continue; }
                    int L = int(w.size()) - 1;
                    if (alone.count(L) && B(L) == U'ư') { w[L] = isUp(L) ? 'W' : 'w'; alone.erase(L); lastW.clear(); wOff = true; continue; }
                    std::vector<int> un;
                    for (int i : lastW) if (i >= a && i <= b && in(B(i), U"ăơư")) un.push_back(i);
                    if (un.empty()) for (int i = a; i <= b; ++i) if (in(B(i), U"ăơư") && !alone.count(i)) un.push_back(i);
                    if (!un.empty()) {
                        for (int i : un) set(i, B(i) == U'ă' ? 'a' : B(i) == U'ơ' ? 'o' : 'u');
                        lastW.clear(); wOff = true; fix(); w += ch; continue;
                    }
                } else if (!wOff && !has) { w += up ? U'Ư' : U'ư'; alone.insert(int(w.size()) - 1); lastW.clear(); continue; }
                w += ch; continue;
            }
            if (in(lo, U"aeo") && !circOff.count(lo) && ok) {
                char32_t ci = lo == 'a' ? U'â' : lo == 'e' ? U'ê' : U'ô'; int i;
                for (i = b; i >= a && split(w[i]).first != lo; --i) {}
                if (i >= a) { set(i, ci); fix(); continue; }
                for (i = b; i >= a && split(w[i]).first != ci; --i) {}
                if (i >= a) { set(i, lo); circOff.insert(lo); fix(); w += ch; continue; }
            }
            if (lo == 'd' && !dOff && !w.empty() && (w.size() == 1 || ok)) {
                char32_t f = lower(w[0]);
                if (f == 'd') { w[0] = isUp(0) ? U'Đ' : U'đ'; continue; }
                if (f == U'đ') { w[0] = isUp(0) ? 'D' : 'd'; dOff = true; w += ch; continue; }
            }
            int t = idx(U"sfrxj", lo) + 1;
            if (((t > 0 && !toneOff.count(t)) || lo == 'z') && ok) {
                auto [ti, cur] = tone();
                if (lo == 'z') { if (ti >= 0) { w[ti] = with(split(w[ti]).first, 0, isUp(ti)); continue; } }
                else {
                    int p = place();
                    if (p >= 0) {
                        if (cur == t) { w[ti] = with(split(w[ti]).first, 0, isUp(ti)); toneOff.insert(t); w += ch; }
                        else { if (ti >= 0 && ti != p) w[ti] = with(split(w[ti]).first, 0, isUp(ti)); w[p] = with(split(w[p]).first, t, isUp(p)); }
                        continue;
                    }
                }
            }
            w += ch; fix();
        }
        return w;
    }
};

// ---------------------------------------------------------------- Ethiopic
static U ethiopic(const U &raw) {
    static const std::map<char32_t, int> C = {{'h', 0x1200}, {'l', 0x1208}, {'H', 0x1210}, {'m', 0x1218}, {'r', 0x1228}, {'s', 0x1230}, {'x', 0x1238}, {'q', 0x1240},
        {'Q', 0x1250}, {'b', 0x1260}, {'v', 0x1268}, {'t', 0x1270}, {'c', 0x1278}, {'X', 0x1280}, {'n', 0x1290}, {'N', 0x1298}, {'k', 0x12A8}, {'K', 0x12B8},
        {'w', 0x12C8}, {'z', 0x12D8}, {'Z', 0x12E0}, {'y', 0x12E8}, {'d', 0x12F0}, {'D', 0x12F8}, {'j', 0x1300}, {'g', 0x1308}, {'G', 0x1318}, {'T', 0x1320},
        {'C', 0x1328}, {'P', 0x1330}, {'S', 0x1338}, {'f', 0x1348}, {'F', 0x1348}, {'p', 0x1350}, {'B', 0x1260}, {'V', 0x1268}, {'L', 0x1208}, {'M', 0x1218},
        {'R', 0x1228}, {'Y', 0x12E8}, {'J', 0x1300}, {'W', 0x12C8}};
    static const std::map<char32_t, int> O = {{'e', 0}, {'u', 1}, {'U', 1}, {'i', 2}, {'I', 2}, {'a', 3}, {'A', 3}, {'E', 4}, {'o', 6}, {'O', 6}};
    static const std::map<char32_t, char32_t> AL = {{'a', U'አ'}, {'A', U'ኣ'}, {'u', U'ኡ'}, {'U', U'ኡ'}, {'i', U'ኢ'}, {'I', U'እ'}, {'e', U'እ'}, {'E', U'ኤ'}, {'o', U'ኦ'}, {'O', U'ኦ'}};
    static const std::map<U, int> DI = {{U"sh", 0x1238}, {U"ch", 0x1278}, {U"ny", 0x1298}, {U"zh", 0x12E0}, {U"Sh", 0x1238}, {U"Ch", 0x1328}};
    auto fidel = [](char32_t c) { return c >= 0x1200 && c <= 0x137F; };
    auto ord = [](char32_t c) { return int(c - 0x1200) % 8; };
    auto exists = [](int c) { return c != 0x1249 && c != 0x1257 && c != 0x1259 && c != 0x12B1 && c != 0x12B6 && c != 0x12B7 && c != 0x12BF && c != 0x12C1 && c != 0x12C6 && c != 0x12C7 && c != 0x12D7 && c != 0x1311; };
    U o; char32_t prev = 0; bool live = false;
    for (char32_t ch : raw) {
        char32_t last = o.empty() ? 0 : o.back();
        auto c = C.find(ch);
        if (c != C.end()) {
            auto d = prev ? DI.find(U{prev, lower(ch)}) : DI.end();
            if (live && d != DI.end() && fidel(last) && ord(last) == 5) o.back() = char32_t(d->second + 5); else o += char32_t(c->second + 5);
            live = true;
        } else if (auto v = O.find(ch); v != O.end()) {
            size_t n = o.size();
            if (live && (ch == 'a' || ch == 'A') && last == U'ው' && n >= 2 && prev == 'w' && fidel(o[n - 2]) && ord(o[n - 2]) == 5 && exists(int(o[n - 2]) + 2)) {
                char32_t s = o[n - 2] + 2; o.resize(n - 2); o += s; live = false;
            } else if (live && fidel(last) && ord(last) == 5 && exists(int(last) - 5 + v->second)) { o.back() = char32_t(last - 5 + v->second); live = v->second == 2; }
            else if (live && ch == 'e' && prev == 'i' && fidel(last) && ord(last) == 2) { o.back() = last + 2; live = false; }
            else { o += AL.at(ch); live = false; }
        } else { o += ch; live = false; }
        prev = ch;
    }
    return o;
}

// ---------------------------------------------------------------- Bangla (Avro)
static bool starts(const U &s, size_t i, const U &p) { return s.compare(i, p.size(), p) == 0; }
static U bangla(const U &raw) {
    struct V { U p, ind, kar; }; struct K { U p, t; bool sign; };
    static const V VO[] = {{U"rri", U"ঋ", U"ৃ"}, {U"OI", U"ঐ", U"ৈ"}, {U"OU", U"ঔ", U"ৌ"}, {U"ee", U"ঈ", U"ী"}, {U"oo", U"ঊ", U"ূ"}, {U"aa", U"আ", U"া"}, {U"a", U"আ", U"া"},
        {U"A", U"আ", U"া"}, {U"i", U"ই", U"ি"}, {U"I", U"ঈ", U"ী"}, {U"u", U"উ", U"ু"}, {U"U", U"ঊ", U"ূ"}, {U"e", U"এ", U"ে"}, {U"E", U"এ", U"ে"}, {U"O", U"ও", U"ো"}};
    static const K CO[] = {{U"chh", U"ছ", 0}, {U"kSh", U"ক্ষ", 0}, {U"kkh", U"ক্ষ", 0}, {U"ngg", U"ঙ্গ", 0}, {U"ngk", U"ঙ্ক", 0}, {U"jNG", U"জ্ঞ", 0}, {U"gyn", U"জ্ঞ", 0}, {U"Ch", U"ছ", 0},
        {U"ch", U"চ", 0}, {U"kh", U"খ", 0}, {U"gh", U"ঘ", 0}, {U"jh", U"ঝ", 0}, {U"Th", U"ঠ", 0}, {U"th", U"থ", 0}, {U"Dh", U"ঢ", 0}, {U"dh", U"ধ", 0}, {U"ph", U"ফ", 0}, {U"bh", U"ভ", 0},
        {U"sh", U"শ", 0}, {U"Sh", U"ষ", 0}, {U"Rh", U"ঢ়", 0}, {U"Ng", U"ঙ", 0}, {U"NG", U"ঞ", 0}, {U"ng", U"ং", 1}, {U"t`", U"ৎ", 1}, {U"k", U"ক", 0}, {U"K", U"খ", 0}, {U"g", U"গ", 0},
        {U"G", U"ঘ", 0}, {U"c", U"চ", 0}, {U"C", U"ছ", 0}, {U"j", U"জ", 0}, {U"J", U"য", 0}, {U"T", U"ট", 0}, {U"t", U"ত", 0}, {U"D", U"ড", 0}, {U"d", U"দ", 0}, {U"N", U"ণ", 0}, {U"n", U"ন", 0},
        {U"p", U"প", 0}, {U"P", U"ফ", 0}, {U"f", U"ফ", 0}, {U"F", U"ফ", 0}, {U"b", U"ব", 0}, {U"B", U"ভ", 0}, {U"v", U"ভ", 0}, {U"V", U"ভ", 0}, {U"m", U"ম", 0}, {U"M", U"ম", 0}, {U"z", U"য", 0},
        {U"Z", U"য", 0}, {U"r", U"র", 0}, {U"R", U"ড়", 0}, {U"l", U"ল", 0}, {U"L", U"ল", 0}, {U"S", U"শ", 0}, {U"s", U"স", 0}, {U"h", U"হ", 0}, {U"H", U"ঃ", 1}, {U"q", U"ক", 0}, {U"Q", U"ক", 0},
        {U"x", U"ক্স", 0}, {U"X", U"ক্স", 0}};
    const char32_t HAS = 0x09CD;
    enum { START, VOW, CON, SIGN } prev = START;
    U o;
    for (size_t i = 0; i < raw.size();) {
        char32_t c = raw[i];
        if (starts(raw, i, U",,")) { o += HAS; prev = SIGN; i += 2; continue; }
        if (c == '^') { o += U'ঁ'; prev = SIGN; ++i; continue; }
        if (c == '`') { prev = START; ++i; continue; }
        if (c == 'y' || c == 'Y') { if (c == 'y' && prev == CON) { o += HAS; o += U'য'; } else o += U"য়"; prev = CON; ++i; continue; }
        if (c == 'w' || c == 'W') { if (prev == CON) { o += HAS; o += U'ব'; } else { o += U'ও'; prev = VOW; } ++i; continue; }
        bool done = false;
        for (auto &v : VO) if (starts(raw, i, v.p)) { o += prev == CON ? v.kar : v.ind; prev = VOW; i += v.p.size(); done = true; break; }
        if (done) continue;
        if (c == 'o') { if (prev == START) o += U'অ'; else if (prev != CON) o += U'ও'; prev = VOW; ++i; continue; }
        for (auto &k : CO) if (starts(raw, i, k.p)) {
            if (!k.sign && prev == CON) o += HAS;
            o += k.t; prev = k.sign ? SIGN : CON; i += k.p.size(); done = true; break;
        }
        if (done) continue;
        o += c; prev = START; ++i;
    }
    return o;
}

// ---------------------------------------------------------------- Kana
struct Tok { std::string text; int end; };
static const std::unordered_map<std::string, std::string> &kanaTable() {
    static const auto T = [] {
        std::unordered_map<std::string, std::string> m;
        const char *vow = "aiueo";
        auto row = [&](const char *c, const char *k) { U u = dec(k); for (int i = 0; i < 5; ++i) m[std::string(c) + vow[i]] = enc(U{u[i]}); };
        row("", "あいうえお"); row("k", "かきくけこ"); row("g", "がぎぐげご"); row("s", "さしすせそ"); row("z", "ざじずぜぞ"); row("t", "たちつてと"); row("d", "だぢづでど");
        row("n", "なにぬねの"); row("h", "はひふへほ"); row("b", "ばびぶべぼ"); row("p", "ぱぴぷぺぽ"); row("m", "まみむめも"); row("r", "らりるれろ"); row("x", "ぁぃぅぇぉ"); row("l", "ぁぃぅぇぉ");
        const char *P[][2] = {{"ya", "や"}, {"yu", "ゆ"}, {"yo", "よ"}, {"wa", "わ"}, {"wo", "を"}, {"shi", "し"}, {"chi", "ち"}, {"tsu", "つ"}, {"fu", "ふ"}, {"ji", "じ"}, {"nn", "ん"}, {"n'", "ん"}, {"-", "ー"},
            {"xtsu", "っ"}, {"ltsu", "っ"}, {"xya", "ゃ"}, {"xyu", "ゅ"}, {"xyo", "ょ"}, {"lya", "ゃ"}, {"lyu", "ゅ"}, {"lyo", "ょ"}, {"she", "しぇ"}, {"je", "じぇ"}, {"che", "ちぇ"}, {"fa", "ふぁ"}, {"fi", "ふぃ"},
            {"fe", "ふぇ"}, {"fo", "ふぉ"}, {"wi", "うぃ"}, {"we", "うぇ"}, {"va", "ゔぁ"}, {"vi", "ゔぃ"}, {"vu", "ゔ"}, {"ve", "ゔぇ"}, {"vo", "ゔぉ"}, {"thi", "てぃ"}, {"dhi", "でぃ"}, {"twu", "とぅ"}, {"dwu", "どぅ"}};
        for (auto &p : P) m[p[0]] = p[1];
        const char *I[][2] = {{"ky", "き"}, {"gy", "ぎ"}, {"sh", "し"}, {"sy", "し"}, {"j", "じ"}, {"jy", "じ"}, {"zy", "じ"}, {"ch", "ち"}, {"cy", "ち"}, {"ty", "ち"}, {"dy", "ぢ"}, {"ny", "に"}, {"hy", "ひ"}, {"by", "び"}, {"py", "ぴ"}, {"my", "み"}, {"ry", "り"}};
        for (auto &p : I) { m.emplace(std::string(p[0]) + "a", std::string(p[1]) + "ゃ"); m.emplace(std::string(p[0]) + "u", std::string(p[1]) + "ゅ"); m.emplace(std::string(p[0]) + "o", std::string(p[1]) + "ょ"); }
        return m;
    }();
    return T;
}
static std::vector<Tok> kanaTokens(const std::string &raw) {
    std::string s = raw; for (auto &c : s) c = c >= 'A' && c <= 'Z' ? char(c + 32) : c;
    auto &T = kanaTable(); std::vector<Tok> o;
    for (size_t i = 0; i < s.size();) {
        char c = s[i];
        if (i + 1 < s.size() && c == s[i + 1] && c >= 'a' && c <= 'z' && !std::strchr("aiueon", c)) { ++i; o.push_back({"っ", int(i)}); continue; }
        // konnichiha: the second n starts the next syllable
        if (c == 'n' && i + 2 < s.size() && s[i + 1] == 'n' && std::strchr("aiueoy", s[i + 2])) { ++i; o.push_back({"ん", int(i)}); continue; }
        if (c == 'n' && i + 1 < s.size() && !std::strchr("aiueoy'n", s[i + 1])) { ++i; o.push_back({"ん", int(i)}); continue; }
        bool hit = false;
        for (int L = 4; L >= 1 && !hit; --L) if (i + L <= s.size()) { auto f = T.find(s.substr(i, L)); if (f != T.end()) { i += L; o.push_back({f->second, int(i)}); hit = true; } }
        if (!hit) { ++i; o.push_back({s.substr(i - 1, 1), int(i)}); }
    }
    return o;
}
static std::string katakana(const std::string &h) { U u = dec(h); for (auto &c : u) if (c >= U'ぁ' && c <= U'ゖ') c += 0x60; return enc(u); }
static bool hasUpper(const std::string &s) { return std::any_of(s.begin(), s.end(), [](char c) { return c >= 'A' && c <= 'Z'; }); }

U composeText(const std::string &k, const U &raw) {
    if (k == "HANGUL") return hangul(raw);
    if (k == "TELEX") { Telex t; return t.run(raw); }
    if (k == "ETHIOPIC") return ethiopic(raw);
    if (k == "BANGLA_PHONETIC") return bangla(raw);
    if (k == "KANA") { std::string r = enc(raw), h; for (auto &t : kanaTokens(r)) h += t.text; return dec(hasUpper(r) ? katakana(h) : h); }
    return raw;
}

// ---------------------------------------------------------------- dictionaries
int CjkDict::load(const std::string &kind, const std::string &path) {
    if (kind_ == kind + path && !list_.empty()) return int(list_.size());
    blob_.clear(); list_.clear(); initials_.clear(); valid_.clear(); kind_.clear();
    std::ifstream f(path, std::ios::binary);
    if (!f) return 0;
    blob_.assign((std::istreambuf_iterator<char>(f)), {});
    std::set<std::string> valid;
    std::string extra;   // Pinyin keys without separators, appended after the file text
    const uint32_t base = uint32_t(blob_.size());
    int rank = 0;
    for (size_t p = 0; p < base;) {
        size_t e = blob_.find('\n', p); if (e == std::string::npos) e = base;
        std::string_view l(blob_.data() + p, e - p);
        if (!l.empty() && l.back() == '\r') l.remove_suffix(1);
        if (kind == "KANA") {
            size_t a = l.find('\t'), b = a == std::string_view::npos ? a : l.find('\t', a + 1);
            if (b != std::string_view::npos)
                list_.push_back({uint32_t(p), uint32_t(a), uint32_t(p + b + 1), uint32_t(l.size() - b - 1), std::atoi(std::string(l.substr(a + 1, b - a - 1)).c_str()), 0});
        } else {
            size_t a = l.find_first_of(" \t");
            if (a != std::string_view::npos) {
                std::string_view r = l.substr(a + 1); std::string key, ini, syl; int n = 0;
                auto end = [&] { if (!syl.empty()) { valid.insert(syl); ini += syl[0]; ++n; syl.clear(); } };
                for (char c : r) { if (c == '\'' || c == ' ') end(); else if (c >= 'a' && c <= 'z') { syl += c; key += c; } }
                end();
                if (n > 0) {
                    list_.push_back({base + uint32_t(extra.size()), uint32_t(key.size()), uint32_t(p), uint32_t(a), rank, uint8_t(std::min(n, 255))});
                    extra += key;
                    if (n >= 2 && n <= 8) initials_.emplace_back(ini, uint32_t(rank));
                    ++rank;
                }
            }
        }
        p = e + 1;
    }
    blob_ += extra; blob_.shrink_to_fit();
    std::vector<uint32_t> at;
    std::vector<uint32_t> order(list_.size());
    for (uint32_t i = 0; i < order.size(); ++i) order[i] = i;
    std::sort(order.begin(), order.end(), [&](uint32_t a, uint32_t b) { auto x = key(list_[a]), y = key(list_[b]); return x != y ? x < y : list_[a].cost < list_[b].cost; });
    std::vector<Entry> sorted; sorted.reserve(list_.size()); at.resize(list_.size());
    for (uint32_t i = 0; i < order.size(); ++i) { sorted.push_back(list_[order[i]]); at[order[i]] = i; }
    list_.swap(sorted);
    std::stable_sort(initials_.begin(), initials_.end(), [](auto &a, auto &b) { return a.first < b.first; });
    for (auto &i : initials_) i.second = at[i.second];
    valid_.assign(valid.begin(), valid.end());
    kind_ = kind + path;
    return int(list_.size());
}
size_t CjkDict::lower(std::string_view k) const { return std::lower_bound(list_.begin(), list_.end(), k, [&](const Entry &e, std::string_view v) { return key(e) < v; }) - list_.begin(); }
bool CjkDict::syllable(const std::string &s) const { return std::binary_search(valid_.begin(), valid_.end(), s); }
bool CjkDict::syllablePrefix(const std::string &s) const { auto i = std::lower_bound(valid_.begin(), valid_.end(), s); return i != valid_.end() && i->compare(0, s.size(), s) == 0; }

std::vector<CjkCandidate> CjkDict::candidates(const std::string &kind, const std::string &raw) const {
    if (raw.empty()) return {};
    return kind == "KANA" ? kana(raw) : pinyin(raw);
}

std::vector<CjkCandidate> CjkDict::pinyin(const std::string &raw) const {
    std::vector<CjkCandidate> out; std::unordered_set<std::string> seen;
    auto add = [&](std::string t, int c) { if (!t.empty() && out.size() < 40 && seen.insert(t).second) out.push_back({std::move(t), c}); };
    std::string norm = raw, clean; std::vector<bool> brk;
    for (auto &c : norm) { if (c >= 'A' && c <= 'Z') c += 32; }
    if (!syllable("lv")) std::replace(norm.begin(), norm.end(), 'v', 'u');
    std::vector<int> rawPos;   // clean index -> raw index after it
    brk.push_back(false);
    for (size_t i = 0; i < norm.size(); ++i) { if (norm[i] == '\'') brk.back() = true; else if (norm[i] >= 'a' && norm[i] <= 'z') { clean += norm[i]; rawPos.push_back(int(i) + 1); brk.push_back(false); } }
    const int all = int(raw.size()), n = int(clean.size());
    if (n == 0 || list_.empty()) { add(raw, all); return out; }
    auto exact = [&](const std::string &k, int syl, int lim, int consumed) {
        int c = 0;
        for (size_t i = lower(k); i < list_.size() && key(list_[i]) == k && c < lim; ++i) if (syl <= 0 || list_[i].syllables == syl) { add(std::string(val(list_[i])), consumed); ++c; }
    };
    auto prefix = [&](const std::string &k, int syl, int lim) {
        std::vector<size_t> f;
        for (size_t i = lower(k); i < list_.size() && key(list_[i]).substr(0, k.size()) == k && f.size() < 400; ++i) if (list_[i].syllables == syl) f.push_back(i);
        std::sort(f.begin(), f.end(), [&](size_t a, size_t b) { return list_[a].cost < list_[b].cost; });
        if (int(f.size()) > lim) f.resize(lim);
        return f;
    };
    // greedy syllables
    std::vector<int> ends;
    for (int i = 0; i < n;) {
        int j = 0;
        for (int L = std::min(6, n - i); L >= 1; --L) { bool x = false; for (int q = i + 1; q < i + L; ++q) x = x || brk[q]; if (!x && syllable(clean.substr(i, L))) { j = L; break; } }
        if (!j) for (int L = std::min(6, n - i); L >= 1; --L) if (syllablePrefix(clean.substr(i, L))) { j = L; break; }
        i += std::max(1, j); ends.push_back(i);
    }
    int lastStart = ends.size() > 1 ? ends[ends.size() - 2] : 0;
    bool partial = !syllable(clean.substr(lastStart));
    bool forced = std::any_of(brk.begin(), brk.end(), [](bool b) { return b; });
    exact(clean, forced ? int(ends.size()) : 0, 12, all);
    if (n >= 3) {   // cheapest split of the whole phrase into dictionary words
        std::vector<float> best(n + 1, 1e9f); std::vector<int> from(n + 1, -1); std::vector<std::string> word(n + 1);
        best[0] = 0;
        for (int i = 0; i < n; ++i) {
            if (best[i] >= 1e9f) continue;
            std::set<std::pair<int, int>> fr{{i, 0}};
            for (int s = 0; s < 4; ++s) {
                std::set<std::pair<int, int>> nx;
                for (auto &p : fr) if (p.second == s) for (int L = 1; L <= 6 && p.first + L <= n; ++L) {
                    bool x = false; for (int q = p.first + 1; q < p.first + L; ++q) x = x || brk[q];
                    if (x) break;
                    std::string sy = clean.substr(p.first, L);
                    if (syllable(sy) || (p.first + L == n && syllablePrefix(sy))) nx.insert({p.first + L, s + 1});
                }
                for (auto &p : nx) {
                    std::string k = clean.substr(i, p.first - i); long hit = -1;
                    for (size_t q = lower(k); q < list_.size() && key(list_[q]) == k; ++q) if (list_[q].syllables == p.second) { hit = long(q); break; }
                    if (hit < 0 && p.first == n) { auto f = prefix(k, p.second, 1); if (!f.empty()) hit = long(f[0]); }
                    if (hit < 0) continue;
                    float c = best[i] + std::log(float(list_[hit].cost) + 2.f) + 3.2f;
                    if (c < best[p.first]) { best[p.first] = c; from[p.first] = i; word[p.first] = std::string(val(list_[hit])); }
                }
                fr = nx;
            }
        }
        if (best[n] < 1e9f) { std::string t; for (int j = n; j > 0; j = from[j]) t = word[j] + t; add(t, all); }
    }
    if (partial) for (size_t i : prefix(clean, int(ends.size()), 10)) add(std::string(val(list_[i])), all);
    if (n >= 2 && n <= 8) {
        auto i = std::lower_bound(initials_.begin(), initials_.end(), clean, [](auto &a, const std::string &b) { return a.first < b; });
        for (int c = 0; i != initials_.end() && i->first == clean && c < 12; ++i, ++c) add(std::string(val(list_[i->second])), all);
    }
    if (out.size() < 4 && n <= 12) for (auto &p : std::initializer_list<std::pair<const char *, const char *>>{{"zh", "z"}, {"ch", "c"}, {"sh", "s"}, {"ang", "an"}, {"eng", "en"}, {"ing", "in"}})
        for (int d = 0; d < 2; ++d) { std::string a = d ? p.second : p.first, b = d ? p.first : p.second; size_t q = clean.find(a); if (q != std::string::npos) { std::string k = clean; k.replace(q, a.size(), b); exact(k, 0, 4, all); } }
    for (int k = int(ends.size()) - 1; k >= 1; --k) exact(clean.substr(0, ends[k - 1]), k, k == 1 ? 24 : 8, rawPos[ends[k - 1] - 1]);
    if (out.empty() && n == 1) for (size_t i : prefix(clean, 1, 16)) add(std::string(val(list_[i])), all);
    add(raw, all);
    return out;
}

std::vector<CjkCandidate> CjkDict::kana(const std::string &raw) const {
    static const std::unordered_set<std::string> WORDS = [] {
        std::unordered_set<std::string> s;
        std::string t = "は が を に で と の も へ や か ね よ な ぞ わ さ ば て た だ し い ない から まで より です ます ました ません ませ まし ませんか でした して した する される できる ので のに けど けれど でも だけ など ほど "
                        "こと もの ため ところ この その あの どの これ それ あれ どれ ここ そこ あそこ ある いる いた った って たい ています ている てる ください だった なかった なく でしょう ましょう ですか ますか とか ながら ように という いい "
                        "ありがとう ございます ございました おはよう こんにちは こんばんは すみません よろしく おねがいします とても すごく ちょっと もう まだ また いつも んです んで ほんとう";
        size_t p = 0; while (p < t.size()) { size_t e = t.find(' ', p); if (e == std::string::npos) e = t.size(); s.insert(t.substr(p, e - p)); p = e + 1; }
        return s;
    }();
    std::vector<CjkCandidate> kan, out; std::unordered_set<std::string> sk, so; const int all = int(raw.size());
    auto addK = [&](std::string t, int c) { if (!t.empty() && sk.insert(t).second) kan.push_back({std::move(t), c}); };
    auto add = [&](std::string t, int c) { if (!t.empty() && out.size() < 40 && so.insert(t).second) out.push_back({std::move(t), c}); };
    auto toks = kanaTokens(raw); int n = int(toks.size());
    std::vector<std::string> pre{""}; for (auto &t : toks) pre.push_back(pre.back() + t.text);
    auto find = [&](std::string_view k) -> const Entry * { size_t i = lower(k); return i < list_.size() && key(list_[i]) == k ? &list_[i] : nullptr; };
    auto words = [&](const Entry *e, int lim) { std::vector<std::string> w; auto v = val(*e); while (!v.empty() && int(w.size()) < lim) { size_t t = v.find('\t'); w.emplace_back(v.substr(0, t)); if (t == std::string_view::npos) break; v.remove_prefix(t + 1); } return w; };
    int ke = n; while (ke > 0 && static_cast<unsigned char>(toks[ke - 1].text[0]) < 0x80) --ke;
    auto consumed = [&](int j) { return j == n ? all : toks[j - 1].end; };
    if (ke == n) if (auto e = find(pre[n])) for (auto &w : words(e, 20)) addK(w, all);
    if (ke >= 2) {
        std::vector<int> best(ke + 1, INT_MAX / 4), from(ke + 1, -1); std::vector<std::string> txt(ke + 1); best[0] = 0;
        for (int j = 1; j <= ke; ++j) for (int i = std::max(0, j - 14); i < j; ++i) {
            if (best[i] >= INT_MAX / 4) continue;
            std::string seg = pre[j].substr(pre[i].size()), w = seg; int c = -1; auto e = find(seg);
            if (WORDS.count(seg)) c = std::min(e ? e->cost : 1200, 1200) + 2500;
            else if (e) { c = e->cost + 2500; for (auto &x : words(e, 6)) if (x != seg) { w = x; break; } if (w != seg) c += j - i == 1 ? 2500 : j - i == 2 ? 800 : 0; }
            else if (j - i == 1) c = 6500;
            if (c >= 0 && best[i] + c < best[j]) { best[j] = best[i] + c; from[j] = i; txt[j] = w; }
        }
        if (best[ke] < INT_MAX / 4) { std::string t; int parts = 0; for (int j = ke; j > 0; j = from[j]) { t = txt[j] + t; ++parts; } if (parts > 1) addK(t, consumed(ke)); }
    }
    for (int j = ke - 1; j >= 1; --j) if (auto e = find(pre[j])) for (auto &w : words(e, j == 1 ? 12 : 6)) addK(w, consumed(j));
    std::string h = pre[n], k = katakana(h); size_t i = 0;
    if (hasUpper(raw)) { add(k, all); add(h, all); }
    else { for (; i < kan.size() && i < 2; ++i) add(kan[i].text, kan[i].consumed); add(k, all); add(h, all); }
    for (; i < kan.size(); ++i) add(kan[i].text, kan[i].consumed);
    add(raw, all);
    return out;
}
}
