package server

import (
	"net/http"

	"github.com/walkerkiller/coursive/daemon/internal/canvas"
)

type canvasHTTPAction = func(http.ResponseWriter, *http.Request) (any, error)

func (s *Server) registerStudyCanvasRoutes(handle func(string, canvasHTTPAction)) {
	register := func(method, operation string, action canvasHTTPAction) {
		handle(method+" /api/canvases/{id}/"+operation, s.canvasRequest(action))
	}

	register("GET", "document", s.studyCanvas)
	register("PUT", "document", s.studyCanvas)
	register("POST", "context", s.studyCanvasContext)
	register("POST", "assets", s.studyCanvasImport)
	register("GET", "pdf-page", s.studyPDFPage)
	register("POST", "document-parse", s.startDocumentParse)
	register("POST", "document-parse/{media}", s.approveDocumentParse)
	register("GET", "reading/{material}", s.studyReadingPosition)
	register("PUT", "reading/{material}", s.studyReadingPosition)
	register("GET", "conversations/{conversation}", s.studyConversation)
	register("PUT", "conversations/{conversation}", s.studyConversation)
	register("POST", "attachments", s.studyAttachmentUpload)
	register("GET", "attachments/{attachment}", s.studyAttachmentRead)
	register("GET", "attachments/{attachment}/image", s.studyAttachmentRead)
	register("POST", "media-binding", s.mediaBinding)
	register("POST", "media", s.studyMedia)
	register("GET", "media/{media}", s.studyMedia)
	register("DELETE", "media/{media}", s.studyMedia)
	register("GET", "media-file/{object}", s.studyVideoFile)
	register("POST", "sources/search", s.studyCourseSources)
	register("POST", "sources/read", s.studyCourseSources)
	register("POST", "sources/resolve", s.studyCourseSources)
	register("POST", "material", s.studyMaterial)
}

func (s *Server) canvasRequest(action canvasHTTPAction) canvasHTTPAction {
	return func(w http.ResponseWriter, r *http.Request) (any, error) {
		kind, id, err := s.Lib.Boards.ResolveCanvas(r.PathValue("id"))
		if err != nil {
			return nil, studyError(err)
		}
		r.SetPathValue("kind", kind)
		r.SetPathValue("id", id)
		if kind == "notebook" {
			r = r.WithContext(canvas.StandaloneContext(r.Context(), id))
		}
		return action(w, r)
	}
}
