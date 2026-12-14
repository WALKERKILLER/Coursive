package mineru

import (
	"context"
	"errors"
)

type uploadReviewKey struct{}
type uploadReview struct {
	mode       string
	options    Options
	credential [32]byte
	authorize  func(context.Context, string) error
}

// ReviewUpload pins the provider recipe and asks for the resolved storage
// destination immediately before sending the private local snapshot.
func ReviewUpload(ctx context.Context, mode string, options Options, credential [32]byte, authorize func(context.Context, string) error) context.Context {
	return context.WithValue(ctx, uploadReviewKey{}, uploadReview{mode, options, credential, authorize})
}
func UploadRequestEndpoint(mode string) string {
	switch mode {
	case "precise":
		return preciseBase + "/file-urls/batch"
	case "flash":
		return flashBase + "/parse/file"
	}
	return ""
}
func ConfirmUpload(ctx context.Context, destination string) error {
	if v, ok := ctx.Value(uploadReviewKey{}).(uploadReview); ok {
		if v.authorize == nil {
			return errors.New("上传尚未获得同意")
		}
		return v.authorize(ctx, destination)
	}
	return errors.New("缺少上传审批")
}
