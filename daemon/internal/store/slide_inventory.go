package store

import (
	"context"
	"database/sql"
	"maps"
	"slices"
	"strings"
)

// IndexSlideInventory rebuilds the local projection while retaining remote
// addresses that still refer to the same frame.
func (s *Store) IndexSlideInventory(ctx context.Context, asset Asset, frames []Slide) error {
	return s.mirrored(ctx, "", func(tx *sql.Tx) error {
		if err := putAsset(ctx, tx, asset); err != nil {
			return err
		}
		return reconcileSlideInventory(ctx, tx, asset, frames)
	}, nil)
}

// ForgetSlideInventory retracts a peer's removed directory, leaving its
// separately discovered remote listing available.
func (s *Store) ForgetSlideInventory(ctx context.Context, asset Asset) error {
	return s.mirrored(ctx, "", func(tx *sql.Tx) error {
		if err := deleteAsset(ctx, tx, asset.LectureID, asset.Kind, asset.Path); err != nil {
			return err
		}
		return reconcileSlideInventory(ctx, tx, asset, nil)
	}, nil)
}

func reconcileSlideInventory(ctx context.Context, q querier, asset Asset, frames []Slide) error {
	existing, err := readSlides(ctx, q, asset.LectureID)
	if err != nil {
		return err
	}
	dir := asset.Path + "/"
	byIndex := make(map[int]Slide, len(existing))
	for _, slide := range existing {
		if strings.HasPrefix(slide.Path, dir) {
			slide.Path = ""
		}
		if slide.Path != "" || slide.RemoteURL != "" {
			byIndex[slide.Idx] = slide
		}
	}
	for _, frame := range frames {
		old := byIndex[frame.Idx]
		if old.Path != "" {
			continue // Another indexed directory owns this frame.
		}
		if old.TSec == frame.TSec {
			frame.RemoteURL = old.RemoteURL
		}
		if frame.Path == "" && frame.RemoteURL == "" {
			delete(byIndex, frame.Idx)
		} else {
			byIndex[frame.Idx] = frame
		}
	}
	next := make([]Slide, 0, len(byIndex))
	for _, id := range slices.Sorted(maps.Keys(byIndex)) {
		next = append(next, byIndex[id])
	}
	if slices.Equal(existing, next) {
		return nil
	}
	return replaceSlides(ctx, q, asset.LectureID, next)
}
