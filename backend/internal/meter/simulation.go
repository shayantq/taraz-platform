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

func ValidateTokens(model string, prompt, completion *int) (Simulation, error) {
	if !modelCode.MatchString(model) || !validNumber(prompt, 1_000_000) || !validNumber(completion, 1_000_000) {
		return Simulation{}, core.ErrInvalidInput
	}
	return Simulation{ModelCode: model, PromptTokens: *prompt, CompletionTokens: *completion}, nil
}

func (input SimulationInput) Validate() (Simulation, error) {
	usage, err := ValidateTokens(input.ModelCode, input.PromptTokens, input.CompletionTokens)
	if err != nil || !validNumber(input.LatencyMs, 120_000) ||
		input.SimulatedStatus == nil || (*input.SimulatedStatus != 200 && (*input.SimulatedStatus < 400 || *input.SimulatedStatus > 599)) {
		return Simulation{}, core.ErrInvalidInput
	}
	usage.LatencyMs, usage.Status = *input.LatencyMs, *input.SimulatedStatus
	return usage, nil
}
