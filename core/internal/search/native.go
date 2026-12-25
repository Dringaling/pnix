// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package search

import (
	"math"
	"strings"
	"unicode"
	"unicode/utf8"
)

// Static list of ~20 Vietnamese accented stopwords ignored at the single-token tier
// (preserved inside multi-word native phrases).
var viNativeStopwords = map[string]bool{
	"và":    true,
	"của":   true,
	"với":   true,
	"các":   true,
	"một":   true,
	"không": true,
	"được":  true,
	"trên":  true,
	"từ":    true,
	"để":    true,
	"này":   true,
	"có":    true,
	"là":    true,
	"cho":   true,
	"trong": true,
	"những": true,
	"khi":   true,
	"như":   true,
	"về":    true,
	"đã":    true,
}

// Vietnamese NFD -> NFC composition table keyed by (baseLower, toneMark).
// Tone marks: 0x0300 (grave), 0x0301 (acute), 0x0303 (tilde), 0x0309 (hook), 0x0323 (dot below).
var viToneCompose = map[rune]map[rune]rune{
	'a': {0x0300: 'à', 0x0301: 'á', 0x0309: 'ả', 0x0303: 'ã', 0x0323: 'ạ'},
	'ă': {0x0300: 'ằ', 0x0301: 'ắ', 0x0309: 'ẳ', 0x0303: 'ẵ', 0x0323: 'ặ'},
	'â': {0x0300: 'ầ', 0x0301: 'ấ', 0x0309: 'ẩ', 0x0303: 'ẫ', 0x0323: 'ậ'},
	'e': {0x0300: 'è', 0x0301: 'é', 0x0309: 'ẻ', 0x0303: 'ẽ', 0x0323: 'ẹ'},
	'ê': {0x0300: 'ề', 0x0301: 'ế', 0x0309: 'ể', 0x0303: 'ễ', 0x0323: 'ệ'},
	'i': {0x0300: 'ì', 0x0301: 'í', 0x0309: 'ỉ', 0x0303: 'ĩ', 0x0323: 'ị'},
	'o': {0x0300: 'ò', 0x0301: 'ó', 0x0309: 'ỏ', 0x0303: 'õ', 0x0323: 'ọ'},
	'ô': {0x0300: 'ồ', 0x0301: 'ố', 0x0309: 'ổ', 0x0303: 'ỗ', 0x0323: 'ộ'},
	'ơ': {0x0300: 'ờ', 0x0301: 'ớ', 0x0309: 'ở', 0x0303: 'ỡ', 0x0323: 'ợ'},
	'u': {0x0300: 'ù', 0x0301: 'ú', 0x0309: 'ủ', 0x0303: 'ũ', 0x0323: 'ụ'},
	'ư': {0x0300: 'ừ', 0x0301: 'ứ', 0x0309: 'ử', 0x0303: 'ữ', 0x0323: 'ự'},
	'y': {0x0300: 'ỳ', 0x0301: 'ý', 0x0309: 'ỷ', 0x0303: 'ỹ', 0x0323: 'ỵ'},
}

var viShapeCompose = map[rune]map[rune]rune{
	'a': {0x0306: 'ă', 0x0302: 'â'},
	'e': {0x0302: 'ê'},
	'o': {0x0302: 'ô', 0x031b: 'ơ'},
	'u': {0x031b: 'ư'},
}

func isVICombiningTone(r rune) bool {
	switch r {
	case 0x0300, 0x0301, 0x0303, 0x0309, 0x0323:
		return true
	default:
		return false
	}
}

func isVICombiningShape(r rune) bool {
	switch r {
	case 0x0302, 0x0306, 0x031b:
		return true
	default:
		return false
	}
}

// NormalizeNFCVI lowercases s and composes Vietnamese NFD combining marks into NFC
// using pure Go stdlib (0 external dependencies).
func NormalizeNFCVI(s string) string {
	// Zero-allocation fast-path for already-lowercase ASCII strings.
	fast := true
	for i := 0; i < len(s); i++ {
		b := s[i]
		if b >= 0x80 || (b >= 'A' && b <= 'Z') {
			fast = false
			break
		}
	}
	if fast {
		return s
	}

	runes := []rune(strings.ToLower(s))
	out := make([]rune, 0, len(runes))
	for i := 0; i < len(runes); {
		base := runes[i]
		i++
		var shape, tone rune
		for i < len(runes) {
			r := runes[i]
			if shape == 0 && isVICombiningShape(r) {
				shape = r
				i++
				continue
			}
			if tone == 0 && isVICombiningTone(r) {
				tone = r
				i++
				continue
			}
			break
		}
		cur := base
		if shape != 0 {
			if m, ok := viShapeCompose[cur]; ok {
				if composed, ok2 := m[shape]; ok2 {
					cur = composed
					shape = 0
				}
			}
		}
		if tone != 0 {
			if m, ok := viToneCompose[cur]; ok {
				if composed, ok2 := m[tone]; ok2 {
					cur = composed
					tone = 0
				}
			}
		}
		out = append(out, cur)
		if shape != 0 {
			out = append(out, shape)
		}
		if tone != 0 {
			out = append(out, tone)
		}
	}
	return string(out)
}

func hasNonASCII(s string) bool {
	for i := 0; i < len(s); i++ {
		if s[i] >= 0x80 {
			return true
		}
	}
	return false
}

// tokenizeUnicodeWords splits a normalized string on non-letter/non-digit boundaries
// using unicode.IsLetter / unicode.IsDigit (never ASCII regex \b).
func tokenizeUnicodeWords(norm string) []string {
	if norm == "" {
		return nil
	}
	return strings.FieldsFunc(norm, func(r rune) bool {
		return !unicode.IsLetter(r) && !unicode.IsDigit(r)
	})
}

type nativeQuery struct {
	words  []string
	tokens []string
	phrase []string // non-nil when len(words) >= 2 and phrase contains >= 1 non-ASCII rune
}

func parseNativeQuery(rawQuery string) nativeQuery {
	norm := NormalizeNFCVI(strings.TrimSpace(rawQuery))
	if norm == "" || !hasNonASCII(norm) {
		return nativeQuery{}
	}
	words := tokenizeUnicodeWords(norm)
	if len(words) == 0 {
		return nativeQuery{}
	}
	nq := nativeQuery{words: words}
	if len(words) >= 2 {
		nq.phrase = words
	}
	seen := make(map[string]bool, len(words))
	for _, w := range words {
		if seen[w] {
			continue
		}
		if utf8.RuneCountInString(w) < 2 || !hasNonASCII(w) || viNativeStopwords[w] {
			continue
		}
		seen[w] = true
		nq.tokens = append(nq.tokens, w)
	}
	return nq
}

func containsWordExact(hayWords []string, target string) bool {
	for _, w := range hayWords {
		if w == target {
			return true
		}
	}
	return false
}

func containsPhraseExact(hayWords, phrase []string) bool {
	if len(phrase) < 2 || len(hayWords) < len(phrase) {
		return false
	}
	limit := len(hayWords) - len(phrase)
	for i := 0; i <= limit; i++ {
		match := true
		for j := 0; j < len(phrase); j++ {
			if hayWords[i+j] != phrase[j] {
				match = false
				break
			}
		}
		if match {
			return true
		}
	}
	return false
}

// matchNativeField computes the additive raw delta contributed by native phrase and
// native token matches on a single text block without double-counting ASCII base.
func matchNativeField(text string, nq nativeQuery, base, tokenRatio, phraseRatio float64, asciiMatched bool) float64 {
	if text == "" || (len(nq.phrase) == 0 && len(nq.tokens) == 0) {
		return 0
	}
	norm := NormalizeNFCVI(text)
	if !hasNonASCII(norm) {
		return 0
	}
	hayWords := tokenizeUnicodeWords(norm)
	if len(hayWords) == 0 {
		return 0
	}

	// Count native token matches (>= 2 runes, >= 1 non-ASCII, not stopword).
	matchedTokens := 0
	for _, tok := range nq.tokens {
		if containsWordExact(hayWords, tok) {
			matchedTokens++
		}
	}

	// 1. Native Phrase (>= 2 contiguous words containing >= 1 non-ASCII rune).
	// Always strictly beats scattered token matches of the same query.
	if len(nq.phrase) >= 2 && containsPhraseExact(hayWords, nq.phrase) {
		delta := base * phraseRatio
		if matchedTokens > 0 {
			delta += float64(matchedTokens) * base * tokenRatio
		}
		if asciiMatched {
			return delta
		}
		return base + delta
	}

	// 2. Native Tokens only.
	if matchedTokens == 0 {
		return 0
	}
	if asciiMatched {
		return float64(matchedTokens) * base * tokenRatio
	}
	return float64(matchedTokens) * base * (1.0 + tokenRatio)
}

// bm25Saturate applies rational saturation Max * x / (x + k).
func bm25Saturate(raw, maxScore, k float64) float64 {
	if raw <= 0 || maxScore <= 0 || k <= 0 {
		return 0
	}
	return maxScore * raw / (raw + k)
}

func bm25SaturateInt(raw, maxScore, k float64) int {
	return int(math.Round(bm25Saturate(raw, maxScore, k)))
}
