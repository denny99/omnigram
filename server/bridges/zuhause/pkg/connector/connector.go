package connector

import (
	"context"
	"fmt"
	"net/http"
	"time"

	"maunium.net/go/mautrix/bridgev2"
	"maunium.net/go/mautrix/bridgev2/database"
)

// ZuhauseConnector ist der NetworkConnector der Bridge "Zuhause".
type ZuhauseConnector struct {
	Bridge *bridgev2.Bridge
	Config Config
}

var (
	_ bridgev2.NetworkConnector = (*ZuhauseConnector)(nil)
)

// UserLoginMetadata liegt in der Datenbank der Bridge (Tabelle user_login, Spalte metadata).
type UserLoginMetadata struct {
	HAURL   string `json:"ha_url"`
	HAToken string `json:"ha_token"`
	// SpaceIcon: Version des Space-Symbols, das schon gesetzt ist (icons.go).
	SpaceIcon string `json:"space_icon,omitempty"`
}

const (
	defaultHAURL    = "http://192.168.0.253:8123"
	loginFlowID     = "ha"
	defaultHermesTO = 180
)

func (zc *ZuhauseConnector) GetName() bridgev2.BridgeName {
	return bridgev2.BridgeName{
		DisplayName:          "Zuhause",
		NetworkURL:           "https://www.home-assistant.io",
		NetworkID:            "zuhause",
		BeeperBridgeType:     "zuhause",
		DefaultPort:          29340,
		DefaultCommandPrefix: "!zuhause",
	}
}

func (zc *ZuhauseConnector) Init(bridge *bridgev2.Bridge) {
	zc.Bridge = bridge
	// Nur leere Felder füllen: LoadConfig hat den Block network: schon eingelesen.
	if zc.Config.DefaultHAURL == "" {
		zc.Config.DefaultHAURL = defaultHAURL
	}
	if zc.Config.Hermes.TimeoutSeconds <= 0 {
		zc.Config.Hermes.TimeoutSeconds = defaultHermesTO
	}
}

func (zc *ZuhauseConnector) Start(ctx context.Context) error {
	if zc.Config.Hermes.URL == "" {
		zc.Bridge.Log.Warn().Msg("network.hermes.url ist leer: der Chat Hermes antwortet nur mit einem Hinweis")
	}
	return nil
}

func (zc *ZuhauseConnector) GetCapabilities() *bridgev2.NetworkGeneralCapabilities {
	return &bridgev2.NetworkGeneralCapabilities{}
}

func (zc *ZuhauseConnector) GetBridgeInfoVersion() (info, capabilities int) {
	return 1, 1
}

func (zc *ZuhauseConnector) GetDBMetaTypes() database.MetaTypes {
	return database.MetaTypes{
		UserLogin: func() any { return &UserLoginMetadata{} },
		Portal:    func() any { return &PortalMetadata{} },
	}
}

func (zc *ZuhauseConnector) GetLoginFlows() []bridgev2.LoginFlow {
	return []bridgev2.LoginFlow{{
		Name:        "Home Assistant",
		Description: "Adresse von Home Assistant und ein langlebiges Zugriffstoken",
		ID:          loginFlowID,
	}}
}

func (zc *ZuhauseConnector) CreateLogin(ctx context.Context, user *bridgev2.User, flowID string) (bridgev2.LoginProcess, error) {
	if flowID != loginFlowID {
		return nil, fmt.Errorf("unbekannter Login-Weg %q", flowID)
	}
	return &HALogin{User: user, Main: zc}, nil
}

// LoadUserLogin baut den Client eines gespeicherten oder neuen Logins.
func (zc *ZuhauseConnector) LoadUserLogin(ctx context.Context, login *bridgev2.UserLogin) error {
	meta, ok := login.Metadata.(*UserLoginMetadata)
	if !ok || meta == nil {
		meta = &UserLoginMetadata{}
		login.Metadata = meta
	}
	// Login wird wiederverwendet (erneutes "login"): alten Client sauber beenden.
	if old, ok := login.Client.(*ZuhauseClient); ok && old != nil {
		old.Disconnect()
	}
	login.Client = newZuhauseClient(zc, login, meta)
	return nil
}

func (zc *ZuhauseConnector) newHAClient(meta *UserLoginMetadata) *HAClient {
	return &HAClient{BaseURL: meta.HAURL, Token: meta.HAToken, HTTP: &http.Client{Timeout: 30 * time.Second}}
}

func (zc *ZuhauseConnector) newHermesClient() *HermesClient {
	return &HermesClient{
		BaseURL: zc.Config.Hermes.URL,
		Key:     zc.Config.Hermes.Key,
		Model:   zc.Config.Hermes.Model,
		HTTP:    &http.Client{Timeout: time.Duration(zc.Config.Hermes.TimeoutSeconds) * time.Second},
	}
}
