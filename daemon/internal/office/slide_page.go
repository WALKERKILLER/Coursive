package office

import (
	"archive/zip"
	"bytes"
	"context"
	"encoding/xml"
	"errors"
	"io"
	"path"
	"strings"
)

type SlideShape struct {
	X, Y, W, H float64
	Text       string
	Image      []byte
}
type SlidePage struct {
	Count         int
	Width, Height float64
	Title         string
	Shapes        []SlideShape
}
type slidePoint struct {
	X float64 `xml:"x,attr"`
	Y float64 `xml:"y,attr"`
}
type slideSize struct {
	W float64 `xml:"cx,attr"`
	H float64 `xml:"cy,attr"`
}
type slideItem struct {
	Offset      slidePoint `xml:"spPr>xfrm>off"`
	Size        slideSize  `xml:"spPr>xfrm>ext"`
	Placeholder struct {
		Type  string `xml:"type,attr"`
		Index string `xml:"idx,attr"`
	} `xml:"nvSpPr>nvPr>ph"`
	Paras []struct {
		Runs []struct {
			Text string `xml:"t"`
		} `xml:"r"`
	} `xml:"txBody>p"`
	Blip struct {
		ID string `xml:"http://schemas.openxmlformats.org/officeDocument/2006/relationships embed,attr"`
	} `xml:"blipFill>blip"`
}
type slideRelation struct {
	ID     string `xml:"Id,attr"`
	Kind   string `xml:"Type,attr"`
	Target string `xml:"Target,attr"`
	Mode   string `xml:"TargetMode,attr"`
}

func slideRelations(entries map[string]*zip.File, part string) (map[string]slideRelation, error) {
	result := map[string]slideRelation{}
	p := path.Join(path.Dir(part), "_rels", path.Base(part)+".rels")
	if entries[p] == nil {
		return result, nil
	}
	var list struct {
		Items []slideRelation `xml:"Relationship"`
	}
	if e := withXML(entries[p], func(d *xml.Decoder) error { return d.Decode(&list) }); e != nil {
		return nil, e
	}
	for _, rel := range list.Items {
		if rel.Mode == "External" {
			continue
		}
		if strings.HasPrefix(rel.Target, "/") {
			rel.Target = path.Clean(strings.TrimPrefix(rel.Target, "/"))
		} else {
			rel.Target = path.Join(path.Dir(part), rel.Target)
		}
		if strings.HasPrefix(rel.Target, "ppt/") {
			result[rel.ID] = rel
		}
	}
	return result, nil
}
func slideItems(ctx context.Context, file *zip.File) ([]slideItem, error) {
	var items []slideItem
	if file == nil || file.UncompressedSize64 > 8<<20 {
		return nil, ErrInvalid
	}
	e := withXML(file, func(d *xml.Decoder) error {
		for {
			if e := ctx.Err(); e != nil {
				return e
			}
			t, e := d.Token()
			if errors.Is(e, io.EOF) {
				return nil
			}
			if e != nil {
				return e
			}
			start, ok := t.(xml.StartElement)
			if !ok || (start.Name.Local != "sp" && start.Name.Local != "pic") {
				continue
			}
			if len(items) >= 2048 {
				return ErrInvalid
			}
			var item slideItem
			if e = d.DecodeElement(&item, &start); e != nil {
				return e
			}
			items = append(items, item)
		}
	})
	return items, e
}

// ReadSlidePage follows presentation order and layout placeholder geometry.
// Only package parts are opened. External relationships and active content
// have no role in rendering a page.
func ReadSlidePage(ctx context.Context, file io.ReaderAt, size int64, page int) (SlidePage, error) {
	var out SlidePage
	z, e := zip.NewReader(file, size)
	if e != nil || len(z.File) > 20000 {
		return out, ErrInvalid
	}
	entries := map[string]*zip.File{}
	for _, f := range z.File {
		if entries[f.Name] != nil {
			return out, ErrInvalid
		}
		entries[f.Name] = f
	}
	pres := "ppt/presentation.xml"
	var doc struct {
		IDs []struct {
			ID     string `xml:"http://schemas.openxmlformats.org/officeDocument/2006/relationships id,attr"`
			Strict string `xml:"http://purl.oclc.org/ooxml/officeDocument/relationships id,attr"`
		} `xml:"sldIdLst>sldId"`
		Size slideSize `xml:"sldSz"`
	}
	if e = withXML(entries[pres], func(d *xml.Decoder) error { return d.Decode(&doc) }); e != nil {
		return out, e
	}
	out.Count = len(doc.IDs)
	if out.Count > 5000 || page < 1 || page > out.Count || doc.Size.W <= 0 || doc.Size.H <= 0 {
		return out, ErrInvalid
	}
	out.Width, out.Height = doc.Size.W, doc.Size.H
	rels, e := slideRelations(entries, pres)
	if e != nil {
		return out, e
	}
	id := doc.IDs[page-1].ID
	if id == "" {
		id = doc.IDs[page-1].Strict
	}
	slide := rels[id]
	if !strings.HasSuffix(slide.Kind, "/slide") {
		return out, ErrInvalid
	}
	children, e := slideRelations(entries, slide.Target)
	if e != nil {
		return out, e
	}
	layout := map[string]slideItem{}
	for _, r := range children {
		if strings.HasSuffix(r.Kind, "/slideLayout") {
			items, e := slideItems(ctx, entries[r.Target])
			if e != nil {
				return out, e
			}
			for _, i := range items {
				layout[i.Placeholder.Index+"|"+i.Placeholder.Type] = i
				layout[i.Placeholder.Index] = i
			}
		}
	}
	items, e := slideItems(ctx, entries[slide.Target])
	if e != nil {
		return out, e
	}
	var imageBytes uint64
	for _, i := range items {
		if i.Size.W == 0 {
			shape, ok := layout[i.Placeholder.Index+"|"+i.Placeholder.Type]
			if !ok {
				shape = layout[i.Placeholder.Index]
			}
			i.Size, i.Offset = shape.Size, shape.Offset
		}
		shape := SlideShape{X: i.Offset.X / out.Width, Y: i.Offset.Y / out.Height, W: i.Size.W / out.Width, H: i.Size.H / out.Height}
		var content strings.Builder
		for _, p := range i.Paras {
			if content.Len() > 0 {
				content.WriteByte('\n')
			}
			for _, r := range p.Runs {
				appendText(&content, r.Text)
			}
		}
		shape.Text = content.String()
		if out.Title == "" && (i.Placeholder.Type == "title" || i.Placeholder.Type == "ctrTitle") {
			out.Title = shape.Text
		}
		if rel := children[i.Blip.ID]; i.Blip.ID != "" && strings.HasSuffix(rel.Kind, "/image") {
			f := entries[rel.Target]
			if f == nil || f.UncompressedSize64 > 8<<20 {
				return out, ErrInvalid
			}
			imageBytes += f.UncompressedSize64
			if imageBytes > 32<<20 {
				return out, ErrInvalid
			}
			rc, e := f.Open()
			if e != nil {
				return out, e
			}
			shape.Image, e = io.ReadAll(io.LimitReader(rc, 8<<20))
			rc.Close()
			if e != nil {
				return out, e
			}
		}
		out.Shapes = append(out.Shapes, shape)
	}
	return out, nil
}

// Binary slides use the current persist directory, not historical or deleted
// slide streams. MS-PPT sections 2.4.14.3 and 2.7.1 define the text references
// and the master-unit rectangle of each visible shape.
func ReadBinarySlidePage(ctx context.Context, file io.ReaderAt, size int64, page int) (SlidePage, error) {
	var result SlidePage
	streams := map[string][]byte{"powerpoint document": nil, "current user": nil, "pictures": nil}
	if e := readCompound(ctx, io.NewSectionReader(file, 0, size), streams); e != nil {
		return result, e
	}
	doc := streams["powerpoint document"]
	e := currentPowerPoint(ctx, doc, streams["current user"], func(current pptRecord, offsets map[uint32]int) error {
		var list, slide []byte
		var outlines []string
		var pictureOffsets []uint32
		visit := func(r pptRecord) error {
			switch {
			case r.kind == 1001 && len(r.body) >= 8:
				result.Width = float64(little.Uint32(r.body))
				result.Height = float64(little.Uint32(r.body[4:]))
			case r.kind == 4080 && r.instance == 0:
				list = r.body
			case r.kind == 0xf007 && len(r.body) >= 32:
				pictureOffsets = append(pictureOffsets, little.Uint32(r.body[28:]))
			}
			return nil
		}
		if e := walkPPTRecords(ctx, current.body, 0, visit); e != nil {
			return e
		}
		if result.Width <= 0 || result.Height <= 0 || page < 1 {
			return ErrInvalid
		}
		for pos := 0; pos < len(list); {
			r, next, e := pptAt(list, pos)
			if e != nil {
				return e
			}
			pos = next
			if r.kind == 1011 {
				result.Count++
				if result.Count > 5000 || len(r.body) < 4 {
					return ErrInvalid
				}
				if result.Count == page {
					offset, ok := offsets[little.Uint32(r.body)]
					s, _, e := pptAt(doc, offset)
					if !ok || e != nil || s.kind != 1006 {
						return ErrInvalid
					}
					slide = s.body
				}
			} else if result.Count == page {
				if r.kind == 3999 {
					outlines = append(outlines, "")
				}
				if len(outlines) > 0 && (r.kind == 4000 || r.kind == 4008) {
					var b strings.Builder
					writePPTText(r, &b)
					outlines[len(outlines)-1] += b.String()
				}
			}
		}
		if slide == nil {
			return ErrInvalid
		}
		return walkPPTRecords(ctx, slide, 0, func(r pptRecord) error {
			if r.kind != 0xf004 {
				return nil
			}
			if len(result.Shapes) >= 2048 {
				return ErrInvalid
			}
			var shape SlideShape
			var body strings.Builder
			e := walkPPTRecords(ctx, r.body, 0, func(atom pptRecord) error {
				raw := atom.body
				switch atom.kind {
				case 0xf010:
					var q [4]float64
					switch len(raw) {
					case 8:
						for i := range q {
							q[i] = float64(int16(little.Uint16(raw[2*i:])))
						}
					case 16:
						for i := range q {
							q[i] = float64(int32(little.Uint32(raw[4*i:])))
						}
					default:
						return ErrInvalid
					}
					shape.X, shape.Y = q[1]/result.Width, q[0]/result.Height
					shape.W, shape.H = (q[2]-q[1])/result.Width, (q[3]-q[0])/result.Height
				case 3998:
					if len(raw) < 4 {
						return ErrInvalid
					}
					idx := little.Uint32(raw)
					if uint64(idx) < uint64(len(outlines)) {
						appendText(&body, outlines[idx])
					}
				case 4000, 4008:
					writePPTText(atom, &body)
				case 0xf00b:
					for i := 0; i < int(atom.instance) && i*6+6 <= len(raw); i++ {
						prop := raw[i*6:]
						if little.Uint16(prop)&0x3fff != 0x104 {
							continue
						}
						index := little.Uint32(prop[2:])
						if index < 1 || uint64(index) > uint64(len(pictureOffsets)) {
							continue
						}
						img, _, e := pptAt(streams["pictures"], int(pictureOffsets[index-1]))
						if e != nil || len(img.body) > 8<<20 {
							continue
						}
						header := img.body[:min(65, len(img.body))]
						for _, sig := range [][]byte{{0xff, 0xd8, 0xff}, {0x89, 'P', 'N', 'G', 13, 10, 26, 10}} {
							if at := bytes.Index(header, sig); at >= 0 {
								shape.Image = img.body[at:]
								break
							}
						}
					}
				}
				return nil
			})
			if e != nil {
				return e
			}
			shape.Text = strings.TrimSpace(body.String())
			if shape.Text != "" || len(shape.Image) > 0 {
				result.Shapes = append(result.Shapes, shape)
			}
			return nil
		})
	})
	return result, e
}
func walkPPTRecords(ctx context.Context, data []byte, depth int, visit func(pptRecord) error) error {
	if depth > 48 {
		return ErrInvalid
	}
	for pos := 0; pos < len(data); {
		if e := ctx.Err(); e != nil {
			return e
		}
		rec, next, e := pptAt(data, pos)
		if e != nil {
			return e
		}
		pos = next
		if e = visit(rec); e != nil {
			return e
		}
		if rec.container || rec.kind == 0xf00d {
			if e = walkPPTRecords(ctx, rec.body, depth+1, visit); e != nil {
				return e
			}
		}
	}
	return nil
}
