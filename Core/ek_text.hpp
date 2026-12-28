// UTF-8/UTF-32 helpers shared by the engine files.
#pragma once
#include <cstring>
#include <string>
#include <string_view>
#include <vector>

namespace ek {
using U = std::u32string;

inline U dec(std::string_view s) {
    U o; o.reserve(s.size());
    for (size_t i = 0; i < s.size();) {
        unsigned char c = s[i];
        int n = c < 0x80 ? 1 : c < 0xE0 ? 2 : c < 0xF0 ? 3 : 4;
        if (i + n > s.size()) break;
        char32_t v = n == 1 ? c : n == 2 ? c & 0x1F : n == 3 ? c & 0x0F : c & 0x07;
        for (int k = 1; k < n; ++k) v = (v << 6) | (static_cast<unsigned char>(s[i + k]) & 0x3F);
        o.push_back(v); i += n;
    }
    return o;
}
inline void put(std::string &o, char32_t c) {
    if (c < 0x80) o += char(c);
    else if (c < 0x800) { o += char(0xC0 | (c >> 6)); o += char(0x80 | (c & 63)); }
    else if (c < 0x10000) { o += char(0xE0 | (c >> 12)); o += char(0x80 | ((c >> 6) & 63)); o += char(0x80 | (c & 63)); }
    else { o += char(0xF0 | (c >> 18)); o += char(0x80 | ((c >> 12) & 63)); o += char(0x80 | ((c >> 6) & 63)); o += char(0x80 | (c & 63)); }
}
inline std::string enc(std::u32string_view s) { std::string o; for (char32_t c : s) put(o, c); return o; }

inline char32_t lower(char32_t c) {
    if (c < 0x80) return c >= 'A' && c <= 'Z' ? c + 32 : c;
    if ((c >= 0xC0 && c <= 0xDE && c != 0xD7) || (c >= 0x391 && c <= 0x3A9) || (c >= 0x410 && c <= 0x42F)) return c + 32;
    if (c >= 0x400 && c <= 0x40F) return c + 80;
    if (c == 0x130) return 'i';
    if (c >= 0x139 && c <= 0x148) return (c & 1) ? c + 1 : c;
    if (c >= 0x179 && c <= 0x17E) return (c & 1) ? c + 1 : c;
    if ((c >= 0x100 && c <= 0x137) || (c >= 0x14A && c <= 0x177) || (c >= 0x460 && c <= 0x481) ||
        (c >= 0x48A && c <= 0x4BF) || (c >= 0x4D0 && c <= 0x52F) || (c >= 0x1E00 && c <= 0x1EFF) || (c >= 0x218 && c <= 0x21B))
        return (c & 1) ? c : c + 1;
    if (c == 0x1A0 || c == 0x1AF) return c + 1;
    if (c >= 0x531 && c <= 0x556) return c + 48;
    return c;
}
inline char32_t upper(char32_t c) {
    if (c < 0x80) return c >= 'a' && c <= 'z' ? c - 32 : c;
    if (c == 0x131) return 'I';
    if (c == 0xDF || c == 0xFF) return c;
    for (int d : {32, 80, 48, 1}) if (c > char32_t(d) && lower(c - d) == c && c - d != c) return c - d;
    return c;
}
inline U lowered(U s) { for (auto &c : s) c = lower(c); return s; }

/// Accent -> base letter.
inline char32_t fold(char32_t c) {
    static const struct { const char32_t *from; char32_t to; } T[] = {
        {U"àáâãäåāăąảạấầẩẫậắằẳẵặ", 'a'}, {U"çćĉċč", 'c'}, {U"ďđ", 'd'}, {U"èéêëēĕėęěẻẽẹếềểễệ", 'e'}, {U"ĝğġģ", 'g'},
        {U"ĥħ", 'h'}, {U"ìíîïĩīĭįıỉị", 'i'}, {U"ĵ", 'j'}, {U"ķ", 'k'}, {U"ĺļľŀł", 'l'}, {U"ñńņňŋ", 'n'},
        {U"òóôõöøōŏőơỏọốồổỗộớờởỡợ", 'o'}, {U"ŕŗř", 'r'}, {U"śŝşšșß", 's'}, {U"ţťŧț", 't'}, {U"ùúûüũūŭůűųưủụứừửữự", 'u'},
        {U"ŵ", 'w'}, {U"ýÿŷỳỷỹỵ", 'y'}, {U"źżž", 'z'}, {U"ё", U'е'}, {U"ά", U'α'}, {U"έ", U'ε'}, {U"ή", U'η'}, {U"ίϊΐ", U'ι'},
        {U"ό", U'ο'}, {U"ύϋΰ", U'υ'}, {U"ώ", U'ω'}, {U"ς", U'σ'}};
    if (c < 0xC0) return c;
    for (auto &t : T) for (const char32_t *p = t.from; *p; ++p) if (*p == c) return t.to;
    return c;
}
inline int copyOut(const std::string &s, char *out, int cap) {
    if (!out || cap <= 0) return 0;
    size_t n = s.size() < size_t(cap - 1) ? s.size() : size_t(cap - 1);
    while (n > 0 && n < s.size() && (static_cast<unsigned char>(s[n]) & 0xC0) == 0x80) --n;
    std::memcpy(out, s.data(), n); out[n] = 0;
    return int(n);
}
}
