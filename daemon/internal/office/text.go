// Package office extracts text from local Word and PowerPoint documents.
package office

import (
	"archive/zip"
	"context"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"strings"
	"unicode/utf8"
)

const MaxText = 800_000
const streamLimit = 64 << 20

var ErrInvalid = errors.New("无效、已加密或不受支持的 Office 文档")

// Read keeps paragraphs and slide order. It does not open external links,
// execute macros or interpret embedded objects.
func Read(ctx context.Context, file *os.File, ext string) (string, error) {
	var out strings.Builder
	var err error
	switch ext {
	case ".docx", ".pptx":
		err = readOpenXML(ctx, file, ext, &out)
	case ".doc", ".ppt":
		err = readBinary(ctx, file, ext, &out)
	default:
		return "", ErrInvalid
	}
	if err != nil {
		return "", err
	}
	return strings.TrimSpace(out.String()), ctx.Err()
}

func appendText(out *strings.Builder, s string) {
	remain := MaxText - out.Len()
	if remain <= 0 {
		return
	}
	if len(s) > remain {
		for !utf8.RuneStart(s[remain]) {
			remain--
		}
		s = s[:remain]
	}
	out.WriteString(s)
}

func readOpenXML(ctx context.Context, file *os.File, ext string, out *strings.Builder) error {
	st, err := file.Stat()
	if err != nil {
		return err
	}
	archive, err := zip.NewReader(file, st.Size())
	if err != nil {
		return fmt.Errorf("%w: %v", ErrInvalid, err)
	}
	if len(archive.File) > 20_000 {
		return ErrInvalid
	}
	entries := make(map[string]*zip.File, len(archive.File))
	for _, entry := range archive.File {
		if entries[entry.Name] != nil {
			return ErrInvalid
		}
		entries[entry.Name] = entry
	}
	if ext == ".docx" {
		return readXMLText(ctx, entries["word/document.xml"], "wordprocessingml", out)
	}

	var pres struct {
		Slides []struct {
			ID       string `xml:"http://schemas.openxmlformats.org/officeDocument/2006/relationships id,attr"`
			StrictID string `xml:"http://purl.oclc.org/ooxml/officeDocument/relationships id,attr"`
		} `xml:"sldIdLst>sldId"`
	}
	if err := withXML(entries["ppt/presentation.xml"], func(d *xml.Decoder) error { return d.Decode(&pres) }); err != nil {
		return err
	}
	var rels struct {
		Items []struct {
			ID     string `xml:"Id,attr"`
			Type   string `xml:"Type,attr"`
			Target string `xml:"Target,attr"`
			Mode   string `xml:"TargetMode,attr"`
		} `xml:"Relationship"`
	}
	if err := withXML(entries["ppt/_rels/presentation.xml.rels"], func(d *xml.Decoder) error { return d.Decode(&rels) }); err != nil {
		return err
	}
	slides := make(map[string]*zip.File)
	for _, rel := range rels.Items {
		if rel.Mode != "External" && strings.HasSuffix(rel.Type, "/slide") {
			target := strings.TrimPrefix(rel.Target, "/")
			if !strings.HasPrefix(rel.Target, "/") {
				target = path.Join("ppt", target)
			}
			if strings.HasPrefix(target, "ppt/slides/") {
				slides[rel.ID] = entries[target]
			}
		}
	}
	for i, slide := range pres.Slides {
		if out.Len() >= MaxText {
			break
		}
		id := slide.ID
		if id == "" {
			id = slide.StrictID
		}
		appendText(out, fmt.Sprintf("\n\n### 第 %d 页\n\n", i+1))
		if err := readXMLText(ctx, slides[id], "drawingml", out); err != nil {
			return err
		}
	}
	return nil
}

func withXML(part *zip.File, read func(*xml.Decoder) error) error {
	if part == nil || part.UncompressedSize64 > streamLimit {
		return ErrInvalid
	}
	f, err := part.Open()
	if err != nil {
		return fmt.Errorf("%w: %v", ErrInvalid, err)
	}
	defer f.Close()
	return read(xml.NewDecoder(io.LimitReader(f, streamLimit+1)))
}

func readXMLText(ctx context.Context, file *zip.File, ns string, out *strings.Builder) error {
	return withXML(file, func(d *xml.Decoder) error {
		for out.Len() < MaxText {
			if err := ctx.Err(); err != nil {
				return err
			}
			token, err := d.Token()
			if errors.Is(err, io.EOF) {
				return nil
			}
			if err != nil {
				return err
			}
			switch v := token.(type) {
			case xml.StartElement:
				if !strings.Contains(v.Name.Space, "/"+ns+"/") {
					continue
				}
				switch v.Name.Local {
				case "t":
					var value string
					if err := d.DecodeElement(&value, &v); err != nil {
						return err
					}
					appendText(out, value)
				case "br":
					appendText(out, "\n")
				case "tab":
					appendText(out, "\t")
				}
			case xml.EndElement:
				if v.Name.Local == "p" && strings.Contains(v.Name.Space, "/"+ns+"/") {
					appendText(out, "\n")
				}
			}
		}
		return nil
	})
}
