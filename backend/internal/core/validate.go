package core

import (
	"errors"
	"regexp"
	"strconv"
	"strings"
	"unicode/utf16"
)

var ErrInvalidInput = errors.New("invalid input")

var (
	digits = regexp.MustCompile(`^[0-9]+$`)
	uuid   = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
)

func Identifier(value string, bits int) (int64, error) {
	if !digits.MatchString(value) {
		return 0, ErrInvalidInput
	}
	id, err := strconv.ParseInt(value, 10, bits)
	if err != nil || id <= 0 {
		return 0, ErrInvalidInput
	}
	return id, nil
}

func Decimal(value string, scale, wholeDigits int) (string, error) {
	whole, fraction, dot := strings.Cut(value, ".")
	if len(whole) > wholeDigits || !digits.MatchString(whole) ||
		(dot && (len(fraction) > scale || !digits.MatchString(fraction))) {
		return "", ErrInvalidInput
	}
	return whole + "." + fraction + strings.Repeat("0", scale-len(fraction)), nil
}

func ValidUUID(value string) bool { return uuid.MatchString(value) }

func Within(value string, length int) bool {
	return len(utf16.Encode([]rune(value))) <= length
}
