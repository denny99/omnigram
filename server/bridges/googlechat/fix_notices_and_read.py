# Zwei Fehler der Bridge, siehe Dockerfile:
# 1. Meldungen („Logged out from Google account“) gingen an einen Bot-Chat, den man längst
#    verlassen hatte, also nirgendwohin. Jetzt prüft die Bridge vor dem Senden, ob man noch drin
#    ist, nimmt sonst den Bot-Chat, in dem man ist, und legt erst dann einen neuen an. Der Zustand
#    steht wie bei bridgev2 als `fi.mau.bridge_state` dabei; daran hängt die Push-Regel der App.
# 2. Chats mit Google-Chat-Apps (Jira …) führt die Bridge als Chat mit sich selbst. „Gelesen“ setzte
#    sie dort nur für den Ghost, der Raum blieb für immer ungelesen. Jetzt auch für den echten
#    Nutzer, und beim vollen Abgleich nach dem Verbinden auch ohne neue Nachrichten.
import os

import mautrix_googlechat

BRIDGE = os.path.dirname(mautrix_googlechat.__file__)


def patch(name, old, new):
    path = os.path.join(BRIDGE, name)
    source = open(path).read()
    assert source.count(old) == 1, f"Stelle nicht eindeutig in {path}, Image hat sich geändert"
    source = source.replace(old, new)
    compile(source, path, "exec")
    open(path, "w").write(source)


patch(
    "user.py",
    "from mautrix.types import MessageType, RoomID, UserID\n",
    "from mautrix.types import MessageType, RoomID, TextMessageEventContent, UserID\n",
)
patch(
    "user.py",
    """    async def get_notice_room(self) -> RoomID:
        if not self.notice_room:
""",
    """    async def _in_notice_room(self, room_id: RoomID) -> bool:
        try:
            members = await self.az.intent.get_joined_members(room_id)
        except Exception:
            self.log.debug("Can't read members of %s", room_id, exc_info=True)
            return False
        return set(members) == {self.mxid, self.az.bot_mxid}

    async def _check_notice_room(self) -> None:
        if self.notice_room and await self._in_notice_room(self.notice_room):
            return
        found = None
        for room_id in await self.az.intent.get_joined_rooms():
            if await po.Portal.get_by_mxid(room_id):
                continue
            if await self._in_notice_room(room_id):
                found = room_id
                break
        self.log.info("Notice room %s is gone, using %s", self.notice_room, found or "a new one")
        self.notice_room = found
        await self.save()
        if not found:
            room_id = await self.get_notice_room()
            puppet = await pu.Puppet.get_by_custom_mxid(self.mxid)
            if puppet:
                await puppet.intent.join_room_by_id(room_id)

    async def get_notice_room(self) -> RoomID:
        if not self.notice_room:
""",
)
patch(
    "user.py",
    """            await self.az.intent.send_text(await self.get_notice_room(), text, msgtype=msgtype)
""",
    """            try:
                await self._check_notice_room()
            except Exception:
                self.log.warning("Failed to check notice room", exc_info=True)
            content = TextMessageEventContent(msgtype=msgtype, body=text)
            if state_event:
                content["fi.mau.bridge_state"] = {
                    "state_event": state_event.value,
                    "timestamp": int(time.time()),
                    "message": text,
                    "remote_id": self.gcid or "",
                    "remote_name": self.name or "",
                }
            await self.az.intent.send_message(await self.get_notice_room(), content)
""",
)
patch(
    "user.py",
    """                    if msg_count > 0:
                        backfilled_count += 1
            else:
                await portal.create_matrix_room(self, info)
""",
    """                    if msg_count > 0:
                        backfilled_count += 1
                elif limit is None:
                    try:
                        await portal.mark_read(self.gcid, info.read_state.last_read_time)
                    except Exception:
                        self.log.warning("Failed to sync read state", exc_info=True)
            else:
                await portal.create_matrix_room(self, info)
""",
)
patch(
    "portal.py",
    """            await puppet.intent_for(self).mark_read(message.mx_room, message.mxid)
""",
    """            await puppet.intent_for(self).mark_read(message.mx_room, message.mxid)
            if puppet.is_real_user and self.other_user_id == puppet.gcid:
                await puppet.intent.mark_read(message.mx_room, message.mxid)
""",
)
print("Meldungen und Gelesen eingespielt:", BRIDGE)
