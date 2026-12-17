package library

import (
	"context"

	"github.com/walkerkiller/coursive/daemon/internal/export"
)

type KnowledgeDoc = export.KnowledgeDoc
type KnowledgeScope = export.KnowledgeScope
type ObsidianResult = export.ObsidianResult

const ObsidianFolder = export.ObsidianFolder

func (l *Library) exports() *export.Service {
	return &export.Service{Root: l.Root, Untitled: UntitledCanvas, Store: l.Store, Native: l.Native, Publication: &l.exportMu, Abs: l.Abs, Courseware: l.Courseware, SpaceCourse: l.SpaceCourse, LectureDirName: l.lectureDirName, RenderTranscript: renderTranscript, HasCanvas: hasCanvas}
}
func (l *Library) KnowledgeDocs(ctx context.Context, scope KnowledgeScope) ([]KnowledgeDoc, error) {
	return l.exports().KnowledgeDocs(ctx, scope)
}
func (l *Library) ExportObsidian(ctx context.Context, vault, folder string, scope KnowledgeScope) (ObsidianResult, error) {
	return l.exports().ExportObsidian(ctx, vault, folder, scope)
}
func (l *Library) ObsidianRoot(vault, folder string) (string, error) {
	return l.exports().ObsidianRoot(vault, folder)
}
