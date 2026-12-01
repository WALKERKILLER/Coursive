package library

import "math"

type draftBounds struct{ left, top, right, bottom float64 }

func (b draftBounds) shift(dx, dy float64) draftBounds {
	return draftBounds{b.left + dx, b.top + dy, b.right + dx, b.bottom + dy}
}
func (b draftBounds) overlaps(c draftBounds) bool {
	return b.left < c.right && c.left < b.right && b.top < c.bottom && c.top < b.bottom
}
func (b draftBounds) union(c draftBounds) draftBounds {
	return draftBounds{min(b.left, c.left), min(b.top, c.top), max(b.right, c.right), max(b.bottom, c.bottom)}
}
func cardBounds(c StudyObject) draftBounds {
	x, y := c.X+c.W/2, c.Y+c.H/2
	co, si := math.Abs(math.Cos(c.Rotation)), math.Abs(math.Sin(c.Rotation))
	w, h := (c.W*co+c.H*si)/2, (c.W*si+c.H*co)/2
	return draftBounds{x - w, y - h, x + w, y + h}
}

// Place the proposal once so all clients preview precisely what acceptance saves.
func layoutDraft(d *CanvasDraft, doc StudyDocument) {
	var occupied []draftBounds
	for _, card := range doc.Objects {
		occupied = append(occupied, cardBounds(card))
	}
	for _, stroke := range doc.Strokes {
		if len(stroke.Points) == 0 {
			continue
		}
		p := stroke.Points[0]
		b := draftBounds{p[0], p[1], p[0], p[1]}
		for _, p := range stroke.Points[1:] {
			b = b.union(draftBounds{p[0], p[1], p[0], p[1]})
		}
		radius := stroke.Width / 2
		occupied = append(occupied, draftBounds{b.left - radius, b.top - radius, b.right + radius, b.bottom + radius})
	}
	var cards []*StudyObject
	var group draftBounds
	for i := range d.Operations {
		op := &d.Operations[i]
		if op.Kind != "add" && op.Kind != "add_widget" {
			continue
		}
		c := op.Card
		if c.W == 0 {
			c.W = 320
		}
		if c.H == 0 {
			c.H = 200
		}
		if c.Layer == "" && len(doc.Layers) > 0 {
			c.Layer = doc.Layers[0].ID
		}
		if len(cards) > 0 && c.X == 0 && c.Y == 0 {
			c.X = group.right + 24
			c.Y = group.top
		}
		b := cardBounds(*c)
		if len(cards) == 0 {
			group = b
		} else {
			group = group.union(b)
		}
		cards = append(cards, c)
	}
	if len(cards) == 0 {
		return
	}
	free := func(b draftBounds) bool {
		for _, o := range occupied {
			if b.overlaps(o) {
				return false
			}
		}
		return true
	}
	if free(group) {
		return
	}
	anchor := occupied[0]
	for _, op := range d.Operations {
		for _, id := range op.EvidenceIDs {
			for _, ev := range d.Evidence {
				if ev.ID == id {
					if i := cardIndex(doc, ev.Anchor.ObjectID); i >= 0 {
						anchor = cardBounds(doc.Objects[i])
					}
				}
			}
		}
	}
	shifts := [][2]float64{{anchor.right + 32 - group.left, anchor.top - group.top}, {anchor.left - group.left, anchor.bottom + 32 - group.top}}
	z := doc.Camera.Z
	if z <= 0 {
		z = 1
	}
	for row := 0; row < 6; row++ {
		for col := 0; col < 8; col++ {
			shifts = append(shifts, [2]float64{(-doc.Camera.X+40+float64(col)*140)/z - group.left, (-doc.Camera.Y+90+float64(row)*100)/z - group.top})
		}
	}
	right := group.left
	for _, o := range occupied {
		right = max(right, o.right)
	}
	shifts = append(shifts, [2]float64{right + 32 - group.left, 0})
	for _, s := range shifts {
		if !free(group.shift(s[0], s[1])) {
			continue
		}
		for _, c := range cards {
			c.X += s[0]
			c.Y += s[1]
		}
		return
	}
}
