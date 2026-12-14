package server

import (
	"bytes"
	"context"
	"encoding/json"
	"image"
	"image/png"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/walkerkiller/coursive/daemon/internal/library"
)

type attachmentPDF struct{}

func (attachmentPDF) Render(_ context.Context, source, dir string, page int) error {
	data, err := os.ReadFile(source)
	if err != nil || !bytes.HasPrefix(data, []byte("%PDF")) {
		return io.ErrUnexpectedEOF
	}
	var b bytes.Buffer
	if err = png.Encode(&b, image.NewRGBA(image.Rect(0, 0, 20, 30))); err != nil {
		return err
	}
	if err = os.WriteFile(filepath.Join(dir, "page.png"), b.Bytes(), 0600); err != nil {
		return err
	}
	raw, _ := json.Marshal(library.StudyPDFPage{Width: 20, Height: 30, File: "page.png", Text: "page", Count: 2})
	return os.WriteFile(filepath.Join(dir, "page.json"), raw, 0600)
}

func TestAttachmentExchangePromotionAndDeletion(t *testing.T) {
	exchange := t.TempDir()
	a, b := folderIntegratedServer(t, exchange), folderIntegratedServer(t, exchange)
	a.Lib.PDF = attachmentPDF{}
	b.Lib.PDF = attachmentPDF{}
	ctx := a.Ctx
	root := a.Data.Roots.Data
	const pdf = "%PDF-simulated-two-pages"
	send := func(name, body, canvas string) library.AttachmentRef {
		ref, e := a.Lib.Attach(ctx, root, canvas, name, strings.NewReader(body))
		if e != nil {
			t.Fatal(e)
		}
		return ref
	}
	ref := send("lesson.pdf", pdf, "")
	if copy := send("copy.pdf", pdf, ""); copy.Hash != ref.Hash {
		t.Fatal(copy)
	}
	var img bytes.Buffer
	png.Encode(&img, image.NewRGBA(image.Rect(0, 0, 3, 3)))
	photo := send("image.png", img.String(), "")
	listing, e := a.Lib.CanvasFolder(ctx, library.PersonalSpace, "")
	if e != nil || len(listing.Items) > 0 {
		t.Fatal(listing, e)
	}
	session := "agent/sessions/example.jsonl"
	raw, _ := json.Marshal([]library.AttachmentRef{ref, photo})
	putFolderIntegration(t, root, session, "{\"type\":\"session\",\"id\":\"example\"}\n{\"type\":\"custom\",\"data\":"+string(raw)+"}\n")
	if _, e = b.Lib.OpenAttachment(ctx, b.Data.Roots.Data, ref); !os.IsNotExist(e) {
		t.Fatal(e)
	}
	syncIntegrated(t, a)
	syncIntegrated(t, b)
	for _, file := range []library.AttachmentRef{ref, photo} {
		f, e := b.Lib.OpenAttachment(ctx, b.Data.Roots.Data, file)
		if e != nil {
			t.Fatal(file, e)
		}
		if file == ref {
			for page := 1; page <= 2; page++ {
				v, bits, e := b.Lib.AttachmentPage(ctx, f, page)
				if e != nil || v.Count != 2 || len(bits) == 0 {
					t.Fatal(v, e)
				}
			}
		}
		f.Close()
	}
	canvas, e := a.Lib.CreateCanvas(ctx, "Notes", nil)
	if e != nil {
		t.Fatal(e)
	}
	local := send("lesson.pdf", pdf, canvas.ID)
	if local.Source != "canvas" {
		t.Fatal(local)
	}
	var material library.AttachmentRef
	for range 2 {
		material, e = a.Lib.PromoteMaterial(ctx, root, ref, library.PersonalSpace)
		if e != nil {
			t.Fatal(e)
		}
		placed, e := a.Lib.PromoteCanvas(ctx, root, ref, canvas.ID, false)
		if e != nil || len(placed.Objects) != 1 {
			t.Fatal(placed, e)
		}
	}
	if e = os.Remove(filepath.Join(root, session)); e != nil {
		t.Fatal(e)
	}
	if e = os.Remove(filepath.Join(root, "agent/attachments/blobs", ref.Hash[:2], ref.Hash)); e != nil {
		t.Fatal(e)
	}
	for _, r := range []library.AttachmentRef{material, local} {
		f, e := a.Lib.OpenAttachment(ctx, root, r)
		if e != nil {
			t.Fatal(e)
		}
		content, _ := io.ReadAll(f)
		f.Close()
		if string(content) != pdf {
			t.Fatal(r)
		}
	}
	_, id, _ := library.SplitCanvasID(canvas.ID)
	doc, e := a.Lib.NotebookCanvas(ctx, id, nil)
	if e != nil || len(doc.Objects) != 1 {
		t.Fatal(doc, e)
	}
	src, e := os.ReadFile(filepath.Join(a.Lib.Root, doc.Objects[0].Source))
	if e != nil || string(src) != pdf {
		t.Fatal(doc.Objects, e)
	}
	listing, e = a.Lib.CanvasFolder(ctx, library.PersonalSpace, "")
	if e != nil || len(listing.Items) != 1 {
		t.Fatal(listing, e)
	}
}
