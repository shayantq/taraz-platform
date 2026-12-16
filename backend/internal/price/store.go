package price

import (
	"context"
	"database/sql"

	"taraz/demo/internal/core"
	"taraz/demo/internal/core/sqlserver"
)

type Store struct{ db *sql.DB }

func New(db *sql.DB) *Store { return &Store{db: db} }

type ModelDraft struct {
	InputCostPer1K, OutputCostPer1K string
	Deprecated                      *bool
}

// UpdateModel keeps the price and availability update atomic for the v1 endpoint.
func (s *Store) UpdateModel(ctx context.Context, id int64, input ModelDraft) error {
	in, inputErr := core.Decimal(input.InputCostPer1K, 4, 8)
	out, outputErr := core.Decimal(input.OutputCostPer1K, 4, 8)
	if inputErr != nil || outputErr != nil || input.Deprecated == nil {
		return core.ErrInvalidInput
	}
	return sqlserver.Affected(s.db.ExecContext(ctx, `UPDATE dbo.AIModels
		SET InputCostPer1K=@input, OutputCostPer1K=@output, IsDeprecated=@deprecated WHERE ModelID=@id`,
		sql.Named("input", in), sql.Named("output", out), sql.Named("deprecated", *input.Deprecated), sql.Named("id", id)))
}
