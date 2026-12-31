# Build from the repository root: docker build -f relay/server/Dockerfile .
FROM golang:1.27-alpine AS build
WORKDIR /src
COPY daemon/go.mod daemon/go.sum ./
RUN go mod download
COPY daemon/ ./
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /coursive-cloud ./cmd/coursive-cloud

FROM scratch
COPY --from=build /coursive-cloud /coursive-cloud
USER 65534:65534
EXPOSE 8787
ENTRYPOINT ["/coursive-cloud", "relay", "-listen", "0.0.0.0:8787"]
