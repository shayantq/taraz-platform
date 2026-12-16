package meter

import (
	"regexp"

	"taraz/demo/internal/core"
)

var modelCode = regexp.MustCompile(`^[a-z0-9._-]{1,100}$`)

type SimulationInput struct {
	ModelCode                      string
	PromptTokens, CompletionTokens *int
	LatencyMs, SimulatedStatus     *int
}

// Simulation is synthetic usage supplied by the existing authenticated demo.
type Simulation struct {
	ModelCode                      string
	PromptTokens, CompletionTokens int
	LatencyMs, Status              int
}

func validNumber(value *int, limit int) bool {
	return value != nil && *value >= 0 && *value <= limit
}

func (input SimulationInput) Validate() (Simulation, error) {
	if !modelCode.MatchString(input.ModelCode) || !validNumber(input.PromptTokens, 1_000_000) ||
		!validNumber(input.CompletionTokens, 1_000_000) || !validNumber(input.LatencyMs, 120_000) ||
		input.SimulatedStatus == nil || (*input.SimulatedStatus != 200 && (*input.SimulatedStatus < 400 || *input.SimulatedStatus > 599)) {
		return Simulation{}, core.ErrInvalidInput
	}
	return Simulation{
		ModelCode: input.ModelCode, PromptTokens: *input.PromptTokens, CompletionTokens: *input.CompletionTokens,
		LatencyMs: *input.LatencyMs, Status: *input.SimulatedStatus,
	}, nil
}
