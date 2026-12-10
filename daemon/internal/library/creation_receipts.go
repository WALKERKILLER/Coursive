package library

import (
	"context"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
)

const creationReceiptSchema = "coursive/creation-receipt@1"
const maxScheduleMatchIDBytes = 1024

var ErrCreationUnavailable = errors.New("原资料已删除或尚未同步")
var ErrCreationIncomplete = errors.New("资料的创建记录尚未同步")

type creationOperation struct {
	kind string
	id   string
}

type creationReceipt struct {
	ScheduleHash string `json:"schedule_sha256,omitempty"`
	Schema       string `json:"schema"`
	Kind         string `json:"kind"`
	EntityID     string `json:"entity_id"`
	Request      string `json:"request_sha256"`
	MatchedID    string `json:"matched_id,omitempty"`
}

func newCreationOperation(kind, key string) (creationOperation, error) {
	if len(key) < 6 || len(key) > 80 {
		return creationOperation{}, ErrStudyInvalid
	}
	for _, ch := range key {
		if (ch < 'a' || ch > 'z') && (ch < '0' || ch > '9') {
			return creationOperation{}, ErrStudyInvalid
		}
	}
	return creationOperation{kind: kind, id: "agent-" + kind + "-" + materialHash([]byte(key))}, nil
}

func (op creationOperation) path() string {
	return "creation-receipts/" + op.kind + "/" + op.id + ".json"
}

func (receipt creationReceipt) path() string {
	return creationOperation{kind: receipt.Kind, id: receipt.EntityID}.path()
}

func (op creationOperation) receipt(payload any) (creationReceipt, error) {
	b, err := json.Marshal(payload)
	if err != nil {
		return creationReceipt{}, err
	}
	return creationReceipt{Schema: creationReceiptSchema, Kind: op.kind, EntityID: op.id, Request: materialHash(b)}, nil
}

func (op creationOperation) read(ctx context.Context, root *os.Root) (creationReceipt, error) {
	var receipt creationReceipt
	if _, err := readLibraryJSON(ctx, root, op.path(), 8192, &receipt); err != nil {
		return receipt, err
	}
	if receipt.Schema != creationReceiptSchema || receipt.Kind != op.kind || receipt.EntityID != op.id || len(receipt.Request) != 64 {
		return receipt, ErrStudyInvalid
	}
	if _, err := hex.DecodeString(receipt.Request); err != nil {
		return receipt, ErrStudyInvalid
	}
	if receipt.MatchedID != "" && (op.kind != "schedule" || receipt.MatchedID == op.id || len(receipt.MatchedID) > maxScheduleMatchIDBytes) {
		return receipt, ErrStudyInvalid
	}
	return receipt, nil
}

// applyCreation serializes lookup and publication against the mirror journal.
// Both callbacks run under the library write lock and must not reacquire it.
func applyCreation[T any](ctx context.Context, l *Library, op creationOperation, expected creationReceipt,
	replay func(creationReceipt) (T, error), publish func(*os.Root) (T, error),
) (T, bool, error) {
	var empty T
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	if err := l.recoverMirrors(ctx); err != nil {
		return empty, false, err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return empty, false, err
	}
	defer root.Close()
	stored, err := op.read(ctx, root)
	switch {
	case err == nil:
		if stored.Request != expected.Request {
			return empty, false, ErrStudyConflict
		}
		result, err := replay(stored)
		return result, false, err
	case !errors.Is(err, os.ErrNotExist):
		return empty, false, err
	}
	result, err := publish(root)
	return result, err == nil, err
}

// creationTarget resolves the exact resource recorded by a receipt. An empty
// ID means the card has not created or matched a resource.
func (l *Library) creationTarget(ctx context.Context, op creationOperation, checkVacant func(context.Context, *os.Root, string) error) (string, error) {
	l.mirrorMu.Lock()
	defer l.mirrorMu.Unlock()
	if err := l.recoverMirrors(ctx); err != nil {
		return "", err
	}
	root, err := os.OpenRoot(l.Root)
	if err != nil {
		return "", err
	}
	defer root.Close()
	receipt, err := op.read(ctx, root)
	if errors.Is(err, os.ErrNotExist) {
		return "", checkVacant(ctx, root, op.id)
	}
	if err != nil {
		return "", err
	}
	if receipt.MatchedID != "" {
		return receipt.MatchedID, nil
	}
	return receipt.EntityID, nil
}
