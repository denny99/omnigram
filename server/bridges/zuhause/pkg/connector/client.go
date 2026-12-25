package connector

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"go.mau.fi/util/ptr"
	"maunium.net/go/mautrix/bridgev2"
	"maunium.net/go/mautrix/bridgev2/database"
	"maunium.net/go/mautrix/bridgev2/networkid"
	"maunium.net/go/mautrix/bridgev2/simplevent"
	"maunium.net/go/mautrix/bridgev2/status"
	"maunium.net/go/mautrix/event"
	"maunium.net/go/mautrix/format"
)

// ZuhauseClient ist der NetworkAPI eines Logins: drei Chats, je mit einem Ghost.
type ZuhauseClient struct {
	Main      *ZuhauseConnector
	UserLogin *bridgev2.UserLogin
	Meta      *UserLoginMetadata
	Handler   *Handler

	badToken atomic.Bool
	msgSeq   atomic.Uint64

	stopMu sync.Mutex
	stop   context.CancelFunc

	// Ein Lock pro Chat: Antworten kommen in der Reihenfolge der Fragen.
	portalLocks map[networkid.PortalID]*sync.Mutex
}

var _ bridgev2.NetworkAPI = (*ZuhauseClient)(nil)

// ErrOnlyText: Bilder, Sprachnachrichten, Dateien usw. werden mit einem Hinweis im Chat abgelehnt.
var ErrOnlyText = bridgev2.WrapErrorInStatus(errors.New("Ich verstehe bisher nur Text. Bilder, Sprachnachrichten und Dateien kann ich nicht verarbeiten.")).
	WithIsCertain(true).WithErrorAsMessage().WithSendNotice(true)

// portalSpec beschreibt einen der drei Chats.
type portalSpec struct {
	ID    networkid.PortalID
	Name  string
	Topic string
}

var portalSpecs = []portalSpec{
	{PortalHermes, "Hermes", "Der Sprachagent Hermes. Jede Nachricht geht an Hermes, ein Gespräch pro Person."},
	{PortalHaus, "Zuhause", "Home Assistant (Assist): „Licht im Wohnzimmer aus“, „status“, „hilfe“."},
	{PortalServer, "Server", "Meldungen vom Server (Event zuhause_notice). Befehle: freigaben, freigabe <name> an|aus."},
}

func specFor(id networkid.PortalID) (portalSpec, bool) {
	for _, s := range portalSpecs {
		if s.ID == id {
			return s, true
		}
	}
	return portalSpec{}, false
}

func newZuhauseClient(zc *ZuhauseConnector, login *bridgev2.UserLogin, meta *UserLoginMetadata) *ZuhauseClient {
	c := &ZuhauseClient{
		Main:        zc,
		UserLogin:   login,
		Meta:        meta,
		portalLocks: make(map[networkid.PortalID]*sync.Mutex, len(portalSpecs)),
	}
	for _, s := range portalSpecs {
		c.portalLocks[s.ID] = &sync.Mutex{}
	}
	c.Handler = &Handler{
		HA:                 zc.newHAClient(meta),
		Hermes:             zc.newHermesClient(),
		Status:             zc.Config.Status,
		HermesConversation: "zuhause:" + string(login.UserMXID),
		OnUnauthorized:     c.markBadCredentials,
	}
	return c
}

func (c *ZuhauseClient) markBadCredentials() {
	c.badToken.Store(true)
	c.UserLogin.BridgeState.Send(status.BridgeState{
		StateEvent: status.StateBadCredentials,
		Error:      "zuhause-ha-unauthorized",
		Message:    "Home Assistant lehnt das Token ab, bitte neu anmelden",
	})
}

// Connect prüft das Token, legt die drei Chats an bzw. aktualisiert sie und startet den Websocket.
func (c *ZuhauseClient) Connect(ctx context.Context) {
	log := c.UserLogin.Log
	if c.Meta.HAURL == "" || c.Meta.HAToken == "" {
		c.markBadCredentials()
		return
	}
	c.UserLogin.BridgeState.Send(status.BridgeState{StateEvent: status.StateConnecting})
	checkCtx, cancel := context.WithTimeout(ctx, 20*time.Second)
	err := c.Handler.HA.CheckAPI(checkCtx)
	cancel()
	switch {
	case errors.Is(err, ErrUnauthorized):
		c.markBadCredentials()
		return
	case err != nil:
		// HA gerade nicht da: trotzdem weiter, der Websocket versucht es mit Backoff.
		log.Warn().Err(err).Msg("Home Assistant nicht erreichbar")
		c.UserLogin.BridgeState.Send(status.BridgeState{
			StateEvent: status.StateTransientDisconnect,
			Error:      "zuhause-ha-unreachable",
			Message:    err.Error(),
		})
	default:
		c.badToken.Store(false)
		c.UserLogin.BridgeState.Send(status.BridgeState{StateEvent: status.StateConnected})
	}

	c.syncPortals()
	go c.ensureSpaceIcon(c.UserLogin.Bridge.BackgroundCtx)

	listenCtx, stop := context.WithCancel(c.UserLogin.Bridge.BackgroundCtx)
	c.stopMu.Lock()
	if c.stop != nil {
		c.stop()
	}
	c.stop = stop
	c.stopMu.Unlock()
	listener := &NoticeListener{
		BaseURL:      c.Meta.HAURL,
		Token:        c.Meta.HAToken,
		Log:          log.With().Str("component", "ha_websocket").Logger(),
		OnNotice:     c.postNotice,
		OnAuthFailed: c.markBadCredentials,
		OnConnected: func() {
			c.badToken.Store(false)
			c.UserLogin.BridgeState.Send(status.BridgeState{StateEvent: status.StateConnected})
		},
		OnDisconnect: func(err error) {
			c.UserLogin.BridgeState.Send(status.BridgeState{
				StateEvent: status.StateTransientDisconnect,
				Error:      "zuhause-ha-websocket",
				Message:    err.Error(),
			})
		},
	}
	go listener.Run(listenCtx)
	if c.Main.Config.Status.WidgetEvent {
		go c.Handler.WatchStatus(listenCtx, c.queueWidgetStatus)
	}
}

// syncPortals legt die drei DM-Räume an (ChatResync mit CreatePortal) oder frischt Name und Ghost auf.
func (c *ZuhauseClient) syncPortals() {
	for _, spec := range portalSpecs {
		c.UserLogin.QueueRemoteEvent(&simplevent.ChatResync{
			EventMeta: simplevent.EventMeta{
				Type:         bridgev2.RemoteEventChatResync,
				PortalKey:    c.portalKey(spec.ID),
				CreatePortal: true,
				Timestamp:    time.Now(),
			},
			ChatInfo: c.chatInfo(spec),
		})
	}
}

func (c *ZuhauseClient) Disconnect() {
	c.stopMu.Lock()
	defer c.stopMu.Unlock()
	if c.stop != nil {
		c.stop()
		c.stop = nil
	}
}

func (c *ZuhauseClient) IsLoggedIn() bool {
	return c.Meta.HAURL != "" && c.Meta.HAToken != "" && !c.badToken.Load()
}

// LogoutRemote: in HA gibt es nichts abzumelden. Das Token bleibt gültig, bis man es im HA-Profil löscht.
func (c *ZuhauseClient) LogoutRemote(ctx context.Context) {
	c.Disconnect()
}

// selfUserID steht als Absender an den eigenen Nachrichten in der Datenbank (message.sender_id hat
// einen Fremdschlüssel auf ghost). Der Ghost bekommt nur eine Zeile in der DB, nie einen Matrix-Nutzer.
func (c *ZuhauseClient) selfUserID() networkid.UserID {
	return networkid.UserID("nutzer_" + string(c.UserLogin.ID))
}

func (c *ZuhauseClient) IsThisUser(ctx context.Context, userID networkid.UserID) bool {
	return userID == c.selfUserID()
}

func (c *ZuhauseClient) GetChatInfo(ctx context.Context, portal *bridgev2.Portal) (*bridgev2.ChatInfo, error) {
	spec, ok := specFor(portal.ID)
	if !ok {
		return nil, fmt.Errorf("unbekannter Chat %q", portal.ID)
	}
	return c.chatInfo(spec), nil
}

func (c *ZuhauseClient) GetUserInfo(ctx context.Context, ghost *bridgev2.Ghost) (*bridgev2.UserInfo, error) {
	return ghostInfo(networkid.PortalID(ghost.ID)), nil
}

func ghostInfo(id networkid.PortalID) *bridgev2.UserInfo {
	spec, ok := specFor(id)
	name := string(id)
	if ok {
		name = spec.Name
	} else if strings.HasPrefix(name, "nutzer_") {
		name = strings.TrimPrefix(name, "nutzer_")
	}
	info := &bridgev2.UserInfo{Name: ptr.Ptr(name), IsBot: ptr.Ptr(true), Identifiers: []string{"zuhause:" + string(id)}}
	if ok {
		info.Avatar = portalAvatar(id)
	}
	return info
}

func (c *ZuhauseClient) portalKey(id networkid.PortalID) networkid.PortalKey {
	return networkid.PortalKey{ID: id, Receiver: c.UserLogin.ID}
}

// chatInfo: DM mit genau einem Ghost (Ghost-ID = Portal-ID) und dem Nutzer.
func (c *ZuhauseClient) chatInfo(spec portalSpec) *bridgev2.ChatInfo {
	ghostID := networkid.UserID(spec.ID)
	return &bridgev2.ChatInfo{
		Name:   ptr.Ptr(spec.Name),
		Topic:  ptr.Ptr(spec.Topic),
		Avatar: portalAvatar(spec.ID),
		Type:   ptr.Ptr(database.RoomTypeDM),
		Members: &bridgev2.ChatMemberList{
			IsFull:      true,
			OtherUserID: ghostID,
			Members: []bridgev2.ChatMember{
				{EventSender: bridgev2.EventSender{IsFromMe: true}, Membership: event.MembershipJoin},
				{EventSender: bridgev2.EventSender{Sender: ghostID}, Membership: event.MembershipJoin, UserInfo: ghostInfo(spec.ID)},
			},
		},
	}
}

// GetCapabilities: nur Text. Dateien, Bearbeiten, Löschen, Reaktionen werden abgelehnt.
func (c *ZuhauseClient) GetCapabilities(ctx context.Context, portal *bridgev2.Portal) *event.RoomFeatures {
	return &event.RoomFeatures{
		ID: "de.family-price.zuhause.capabilities.2026_12_14",
		Formatting: event.FormattingFeatureMap{
			event.FmtBold:       event.CapLevelDropped,
			event.FmtItalic:     event.CapLevelDropped,
			event.FmtInlineCode: event.CapLevelDropped,
			event.FmtCodeBlock:  event.CapLevelDropped,
		},
		File:            event.FileFeatureMap{},
		MaxTextLength:   8000,
		Reply:           event.CapLevelDropped,
		Edit:            event.CapLevelRejected,
		Delete:          event.CapLevelRejected,
		Reaction:        event.CapLevelRejected,
		Thread:          event.CapLevelUnsupported,
		LocationMessage: event.CapLevelRejected,
		Poll:            event.CapLevelRejected,
	}
}

// HandleMatrixMessage nimmt die Nachricht sofort an (Häkchen im Chat) und arbeitet sie im Hintergrund ab,
// weil Hermes 5–30 s braucht und die Event-Schlange des Raums sonst so lange steht.
func (c *ZuhauseClient) HandleMatrixMessage(ctx context.Context, msg *bridgev2.MatrixMessage) (*bridgev2.MatrixMessageResponse, error) {
	switch msg.Content.MsgType {
	case event.MsgText, event.MsgNotice, event.MsgEmote:
	default:
		return nil, ErrOnlyText
	}
	text := strings.TrimSpace(msg.Content.Body)
	portalID := msg.Portal.ID
	if _, ok := specFor(portalID); !ok {
		return nil, fmt.Errorf("unbekannter Chat %q", portalID)
	}
	// Zeile für den eigenen Absender anlegen (siehe selfUserID).
	if _, err := c.UserLogin.Bridge.GetGhostByID(ctx, c.selfUserID()); err != nil {
		return nil, fmt.Errorf("Absender anlegen: %w", err)
	}
	if text != "" {
		go c.process(portalID, text)
	}
	return &bridgev2.MatrixMessageResponse{
		DB: &database.Message{
			ID:        networkid.MessageID(msg.Event.ID),
			SenderID:  c.selfUserID(),
			Timestamp: time.UnixMilli(msg.Event.Timestamp),
		},
	}, nil
}

// process: tippt als Ghost, fragt Hermes bzw. HA und schickt die Antwort als Ghost.
func (c *ZuhauseClient) process(portalID networkid.PortalID, text string) {
	lock := c.portalLocks[portalID]
	lock.Lock()
	defer lock.Unlock()

	ctx := c.UserLogin.Log.WithContext(c.UserLogin.Bridge.BackgroundCtx)
	// Tippen alle 20 s erneuern (Hermes braucht manchmal länger als ein Tipp-Timeout).
	c.typing(portalID, 30*time.Second)
	done := make(chan struct{})
	var wg sync.WaitGroup
	wg.Add(1)
	go func() {
		defer wg.Done()
		ticker := time.NewTicker(20 * time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-done:
				return
			case <-ticker.C:
				c.typing(portalID, 30*time.Second)
			}
		}
	}()
	reply := c.Handler.Handle(ctx, portalID, text)
	close(done)
	wg.Wait()
	c.typing(portalID, 0)
	c.send(portalID, reply)
}

func (c *ZuhauseClient) typing(portalID networkid.PortalID, timeout time.Duration) {
	c.UserLogin.QueueRemoteEvent(&simplevent.Typing{
		EventMeta: simplevent.EventMeta{
			Type:      bridgev2.RemoteEventTyping,
			PortalKey: c.portalKey(portalID),
			Sender:    bridgev2.EventSender{Sender: networkid.UserID(portalID)},
			Timestamp: time.Now(),
		},
		Timeout: timeout,
		Type:    bridgev2.TypingTypeText,
	})
}

// postNotice stellt ein zuhause_notice-Event als m.notice in den gewählten Chat.
func (c *ZuhauseClient) postNotice(n Notice) {
	c.send(NoticeTarget(n.Room), Reply{Text: FormatNotice(n), Notice: true, Markdown: true})
}

// send schickt eine Antwort als Ghost des Chats.
func (c *ZuhauseClient) send(portalID networkid.PortalID, reply Reply) {
	now := time.Now()
	c.UserLogin.QueueRemoteEvent(&simplevent.Message[Reply]{
		EventMeta: simplevent.EventMeta{
			Type:         bridgev2.RemoteEventMessage,
			PortalKey:    c.portalKey(portalID),
			Sender:       bridgev2.EventSender{Sender: networkid.UserID(portalID)},
			CreatePortal: true,
			Timestamp:    now,
		},
		ID:                 networkid.MessageID(fmt.Sprintf("zh-%s-%d-%d", c.UserLogin.ID, now.UnixNano(), c.msgSeq.Add(1))),
		Data:               reply,
		ConvertMessageFunc: convertReply,
	})
}

// convertReply baut den Matrix-Inhalt; Markdown (Hermes, Meldungen) wird zu HTML.
func convertReply(ctx context.Context, portal *bridgev2.Portal, intent bridgev2.MatrixAPI, reply Reply) (*bridgev2.ConvertedMessage, error) {
	var content event.MessageEventContent
	if reply.Markdown {
		content = format.RenderMarkdown(reply.Text, true, false)
	} else {
		content = event.MessageEventContent{Body: reply.Text}
	}
	content.MsgType = event.MsgText
	if reply.Notice {
		content.MsgType = event.MsgNotice
	}
	return &bridgev2.ConvertedMessage{
		Parts: []*bridgev2.ConvertedMessagePart{{
			Type:    event.EventMessage,
			Content: &content,
		}},
	}, nil
}
