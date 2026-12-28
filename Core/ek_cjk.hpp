// Input composers (Hangul, Telex, Ethiopic, Bangla, Kana, Pinyin), ported from Languages.kt, Ethiopic.kt, BanglaPhonetic.kt and Cjk.kt.
#pragma once
#include "ek_text.hpp"
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace ek {
struct CjkCandidate { std::string text; int consumed; };

class CjkDict {
public:
    int load(const std::string &kind, const std::string &path);
    std::vector<CjkCandidate> candidates(const std::string &kind, const std::string &raw) const;
private:
    // reading -> words, stored in one text blob and a sorted index so that 50-120k entries stay small in memory
    struct Entry { uint32_t key, keyLen, val, valLen; int cost; uint8_t syllables; };
    std::string blob_, kind_;
    std::vector<Entry> list_;                    // sorted by (key, cost)
    std::vector<std::pair<std::string, uint32_t>> initials_;
    std::vector<std::string> valid_;             // sorted Pinyin syllables
    std::string_view key(const Entry &e) const { return {blob_.data() + e.key, e.keyLen}; }
    std::string_view val(const Entry &e) const { return {blob_.data() + e.val, e.valLen}; }
    size_t lower(std::string_view k) const;
    bool syllable(const std::string &s) const;
    bool syllablePrefix(const std::string &s) const;
    std::vector<CjkCandidate> pinyin(const std::string &raw) const;
    std::vector<CjkCandidate> kana(const std::string &raw) const;
};

U composeText(const std::string &kind, const U &raw);
}
