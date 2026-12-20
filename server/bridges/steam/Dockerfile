# matrix-steam-bridge 1.5.0 mit Messenger-Patch (messenger-left-portals.patch): Chats, die man verlassen
# hat, lädt die Bridge beim Start nicht wieder ein; eine neue Nachricht holt einen zurück. Dazu der Befehl
# `friends` (ganze Freundesliste in einer Antwort, für die Kontakte der Messenger-App) und der
# Online-Status der Freunde als Matrix-Status ihrer Ghosts (online / abwesend / zuletzt online). Quelltext mit
# dem Patch als Commit: ~/IdeaProjects/privat/mautrix-steam, Branch messenger. messenger-left-groups.patch:
# Gruppen, aus denen man in Steam ausgetreten ist, löscht die Bridge beim Start samt Kanälen.
# messenger-sync-dms.patch: Befehl `sync-dms [Tage]` legt Chats mit Verlauf für Freunde an, mit denen es zuletzt
# Nachrichten gab. messenger-rich-presence.patch (C#-Dienst steamkit-service): Rich Presence mit
# Variablen wie %game:mode% (Counter-Strike 2) wird aufgelöst statt roh angezeigt, Unaufgelöstes
# bleibt weg. Deshalb wird neben dem Go-Programm auch der C#-Dienst gebaut.
FROM mcr.microsoft.com/dotnet/sdk:10.0 AS dotnet-builder

RUN apt-get update && \
    apt-get install -y --no-install-recommends protobuf-compiler git ca-certificates && \
    rm -rf /var/lib/apt/lists/*

ARG TARGETARCH
RUN git clone --branch v1.5.0 --depth 1 https://github.com/jasonlaguidice/matrix-steam-bridge /src
WORKDIR /src
COPY messenger-rich-presence.patch /tmp/
RUN git apply /tmp/messenger-rich-presence.patch && \
    if [ "$TARGETARCH" = "arm64" ]; then \
        RID=linux-arm64; \
        export Protobuf_ProtocFullPath=/usr/bin/protoc; \
    else \
        RID=linux-x64; \
    fi && \
    dotnet publish ./SteamBridge/SteamBridge.csproj -c Release -r $RID --self-contained true -o /app && \
    mv /app/SteamBridge /app/steamkit-service

FROM ubuntu:24.04 AS go-builder

COPY --from=golang:1.25 /usr/local/go /usr/local/go
ENV PATH="/usr/local/go/bin:${PATH}" GOTOOLCHAIN=local

RUN apt-get update && \
    apt-get install -y --no-install-recommends gcc g++ libc6-dev libsqlite3-dev libolm-dev git ca-certificates && \
    rm -rf /var/lib/apt/lists/*

RUN git clone --branch v1.5.0 --depth 1 https://github.com/jasonlaguidice/matrix-steam-bridge /src
WORKDIR /src
COPY messenger-left-portals.patch messenger-left-groups.patch messenger-sync-dms.patch /tmp/
RUN git apply /tmp/messenger-left-portals.patch /tmp/messenger-left-groups.patch /tmp/messenger-sync-dms.patch && \
    MAUTRIX_VERSION=$(grep 'maunium.net/go/mautrix ' go.mod | awk '{print $2}' | head -n1) && \
    go build -ldflags="-s -w -X main.Tag=v1.5.0 -X main.Commit=$(git rev-parse HEAD) -X 'main.BuildTime=$(date -Iseconds)' -X 'maunium.net/go/mautrix.GoModVersion=$MAUTRIX_VERSION'" -o steam ./cmd/steam

FROM ghcr.io/jasonlaguidice/matrix-steam-bridge:1.5.0
COPY --from=go-builder --chown=bridge:bridge --chmod=755 /src/steam /app/steam
COPY --from=dotnet-builder --chown=bridge:bridge --chmod=755 /app/steamkit-service /app/steamkit-service
