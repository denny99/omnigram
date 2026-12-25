package connector

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"reflect"
	"slices"
	"strings"
	"sync"
	"testing"
	"testing/synctest"
	"time"

	"github.com/rs/zerolog"
	"maunium.net/go/mautrix/event"

	"teamspeak/pkg/tsquery"
)

func TestGroupClients(t *testing.T) {
	recs := tsquery.ParseRecords(`clid=1 cid=2 client_database_id=1 client_nickname=robin client_type=0` +
		`|clid=2 cid=2 client_database_id=2 client_nickname=Alex\sB client_type=0` +
		`|clid=3 cid=2 client_database_id=3 client_nickname=Matrix client_type=1` + // fremde Query
		`|clid=4 cid=2 client_database_id=4 client_nickname=Matrix\s(2) client_type=0` + // eigene Verbindung
		`|clid=5 cid=2 client_database_id=4 client_nickname=Zoe client_type=0` + // der Inhaber des Query-Logins selbst
		`|clid=6 cid=9 client_database_id=6 client_nickname=Woanders client_type=0`)
	got := groupClients(recs, map[string]bool{"4": true}, map[int]bool{2: true, 3: true})
	want := map[int][]string{2: {"Alex B", "robin", "Zoe"}, 3: {}}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("%v, erwartet %v", got, want)
	}
}

func TestPublishClients(t *testing.T) {
	start := time.UnixMilli(1766692800000)
	meta := &PortalMetadata{JoinURL: "ts3server://x"}
	var sent []string
	send := func(c *event.Content) error {
		data, err := json.Marshal(c)
		if err != nil {
			return err
		}
		// Synapse lehnt ein Event mit einer Kommazahl ganz ab.
		dec := json.NewDecoder(bytes.NewReader(data))
		dec.UseNumber()
		for {
			tok, err := dec.Token()
			if errors.Is(err, io.EOF) {
				break
			}
			if n, ok := tok.(json.Number); ok && strings.ContainsAny(n.String(), ".eE") {
				t.Errorf("Kommazahl %s in %s", n, data)
			}
		}
		sent = append(sent, string(data))
		return nil
	}
	step := func(after time.Duration, wantSent bool, wantAgain time.Duration, names ...string) {
		t.Helper()
		ok, again, err := meta.publishClients(append([]string{}, names...), start.Add(after), send)
		if err != nil || ok != wantSent {
			t.Fatalf("nach %s: geschickt %v (%v), erwartet %v", after, ok, err, wantSent)
		}
		if wantAgain == 0 && !again.IsZero() || wantAgain != 0 && !again.Equal(start.Add(wantAgain)) {
			t.Fatalf("nach %s: wieder um %s", after, again)
		}
	}
	step(0, true, 0) // erste leere Liste
	step(5*time.Minute, false, 0)
	step(6*time.Minute, true, 0, "Alex", "Robin")
	step(6*time.Minute+20*time.Second, false, 7*time.Minute, "Alex") // gedrosselt, mit Termin
	step(6*time.Minute+30*time.Second, false, 0, "Alex", "Robin")    // wieder wie im Raum
	step(7*time.Minute, true, 0, "Alex")
	if want := []string{
		`{"updated":1766692800000,"clients":[]}`,
		`{"updated":1766693160000,"clients":["Alex","Robin"]}`,
		`{"updated":1766693220000,"clients":["Alex"]}`,
	}; !slices.Equal(sent, want) {
		t.Fatalf("geschickt %v", sent)
	}

	// Fehler beim Senden: nicht gemerkt, der nächste Abruf versucht es wieder.
	if ok, _, err := meta.publishClients([]string{"Zoe"}, start.Add(time.Hour), func(*event.Content) error { return errors.New("Synapse weg") }); ok || err == nil {
		t.Fatalf("%v %v", ok, err)
	}
	step(time.Hour+time.Second, true, 0, "Zoe")

	// Neustart: gleicher Stand wird nicht doppelt geschickt, auch die leere Liste nicht.
	for _, names := range [][]string{{"Zoe"}, {}} {
		meta.Clients = names
		data, _ := json.Marshal(meta)
		meta = &PortalMetadata{}
		if err := json.Unmarshal(data, meta); err != nil || meta.JoinURL != "ts3server://x" {
			t.Fatalf("%+v %v", meta, err)
		}
		step(2*time.Hour, false, 0, names...)
	}
}

// fakeQuery ist eine Query, die nur clientlist kennt und Ereignisse schicken kann.
type fakeQuery struct {
	mu    sync.Mutex
	conn  net.Conn
	list  string
	reads []time.Duration
	start time.Time
}

func (f *fakeQuery) serve() {
	sc := bufio.NewScanner(f.conn)
	for sc.Scan() {
		f.mu.Lock()
		f.reads = append(f.reads, time.Since(f.start))
		answer := "error id=2568 msg=insufficient\\sclient\\spermissions\n"
		if f.list != "" {
			answer = f.list + "\nerror id=0 msg=ok\n"
		}
		_, _ = io.WriteString(f.conn, answer)
		f.mu.Unlock()
	}
}

// change ändert die Liste und meldet es mit ereignis (leer = verpasst).
func (f *fakeQuery) change(list, ereignis string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.list = list
	if ereignis != "" {
		_, _ = io.WriteString(f.conn, ereignis+"\n")
	}
}

func (f *fakeQuery) takeReads() []time.Duration {
	f.mu.Lock()
	defer f.mu.Unlock()
	reads := f.reads
	f.reads = nil
	return reads
}

func TestWatchClients(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		cli, srv := net.Pipe()
		const query = "clid=9 cid=1 client_nickname=Matrix client_type=1"
		robin := func(cid int) string {
			return fmt.Sprintf("%s|clid=1 cid=%d client_nickname=Robin client_type=0", query, cid)
		}
		f := &fakeQuery{conn: srv, list: query, start: time.Now()}
		go f.serve()
		c := &TSClient{
			log:         zerolog.Nop(),
			ownClients:  map[string]bool{},
			sessions:    map[int]*channelSession{2: {cid: 2, cancel: func() {}}, 3: {cid: 3}},
			clients:     newClientsTimer(),
			clientRooms: map[int]bool{},
		}
		conn := tsquery.NewConn(cli, nil, c.onNotify(0))
		defer conn.Close()

		// publish wie applyClients, ohne Matrix.
		metas := map[int]*PortalMetadata{2: {}, 3: {}}
		var sent []string
		ctx, cancel := context.WithCancel(t.Context())
		done := make(chan struct{})
		go func() {
			defer close(done)
			c.watchClients(ctx, conn, func(cid int, names []string, now time.Time) {
				_, again, err := metas[cid].publishClients(names, now, func(*event.Content) error {
					sent = append(sent, fmt.Sprintf("%s: %d=%s", time.Since(f.start), cid, strings.Join(names, ",")))
					return nil
				})
				if err != nil {
					t.Error(err)
				}
				if !again.IsZero() {
					c.pullClients(again)
				}
			})
		}()
		check := func(what string, wantReads []time.Duration, wantSent ...string) {
			t.Helper()
			synctest.Wait()
			slices.Sort(sent) // Reihenfolge der Kanäle ist egal
			if reads := f.takeReads(); !slices.Equal(reads, wantReads) || !slices.Equal(sent, wantSent) {
				t.Fatalf("%s: Abrufe %v, geschickt %q\nerwartet %v, %q", what, reads, sent, wantReads, wantSent)
			}
			sent = nil
		}
		s, m := time.Second, time.Minute

		check("Start", []time.Duration{0}, "0s: 2=", "0s: 3=")

		// Ständig Ereignisse: gelesen wird 10 s nach dem ersten, nicht erst nach dem letzten.
		time.Sleep(2 * m)
		f.change(robin(2), "notifycliententerview cfid=0 ctid=2 reasonid=0 clid=1 client_nickname=Robin client_type=0")
		time.Sleep(6 * s)
		f.change(robin(2), "notifyclientmoved ctid=2 reasonid=0 clid=1")
		time.Sleep(5 * s)
		check("Kommen", []time.Duration{2*m + 10*s}, "2m10s: 2=Robin")

		// Wechsel 20 s später: Kanal 3 gleich, Kanal 2 erst 60 s nach seinem letzten Event, ohne neues Ereignis.
		time.Sleep(9 * s)
		f.change(robin(3), "notifyclientmoved ctid=3 reasonid=0 clid=1")
		time.Sleep(m)
		check("Wechseln", []time.Duration{2*m + 30*s, 3*m + 10*s}, "2m30s: 3=Robin", "3m10s: 2=")

		// Verpasstes Ereignis: Die Absicherung findet es 5 Minuten nach dem letzten Abruf.
		f.change(query, "")
		time.Sleep(5 * m)
		check("Absicherung", []time.Duration{8*m + 10*s}, "8m10s: 3=")

		// Fehler oder leere Antwort heißt nicht "niemand da", und die Verbindung bleibt.
		f.change(robin(2), "")
		time.Sleep(5 * m)
		check("wieder da", []time.Duration{13*m + 10*s}, "13m10s: 2=Robin")
		f.change("", "notifyclientleftview cfid=2 ctid=0 reasonid=8 clid=1")
		time.Sleep(m)
		check("Fehler", []time.Duration{13*m + 30*s})

		// Gelöschter Kanal: bekommt noch seine leere Liste.
		c.stopSession(2)
		f.change(robin(1), "notifyclientmoved ctid=1 reasonid=0 clid=1")
		time.Sleep(m)
		check("gelöscht", []time.Duration{14*m + 30*s}, "14m30s: 2=")

		cancel()
		<-done
	})
}

// Die neuen Ereignisse zählen nur auf der Hauptverbindung und lassen die Textlogik in Ruhe.
func TestClientEventsRouting(t *testing.T) {
	for _, name := range []string{"notifycliententerview", "notifyclientleftview", "notifyclientmoved"} {
		c := &TSClient{clients: newClientsTimer(), nicks: map[string]string{}, ownClients: map[string]bool{}}
		later := time.Now().Add(clientsEvery)
		c.clients.set(later)
		n := tsquery.Notification{Name: name, Data: tsquery.Record{"clid": "1", "client_nickname": "Robin", "client_unique_identifier": "abc="}}
		c.onNotify(2)(n)
		if !c.clients.at().Equal(later) {
			t.Errorf("%s auf einer Kanal-Verbindung darf nichts anstoßen", name)
		}
		c.onNotify(0)(n)
		if wait := time.Until(c.clients.at()); wait > clientsDebounce || wait < clientsDebounce-time.Second {
			t.Errorf("%s: nächster Abruf in %s", name, wait)
		}
		if len(c.nicks) != 0 {
			t.Errorf("%s: %v", name, c.nicks)
		}
	}
}
