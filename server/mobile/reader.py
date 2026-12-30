"""Read the current Claude conversation through AT-SPI. No browser API or cookies."""
import hashlib
import json
import re
import time
from urllib.parse import urlsplit

from visible_text import A, shared_frame, set_sidebar

CHAT = re.compile(r"/chat/[a-fA-F0-9-]{36}")
HOME = ("/new", "/")
PAGES = {"/projects", "/artifacts", "/explore", "/plugins", "/chats"}
SKIP = {"dialog", "password text", "tool bar", "entry", "menu", "status bar"}
_last = None


def token(value):
    return hashlib.sha256(value.encode()).hexdigest()[:24]


def path(url):
    u = urlsplit(url or "")
    if u.scheme == "https" and u.netloc == "claude.ai" and (CHAT.fullmatch(u.path) or u.path in HOME):
        return u.path
    return ""


def children(node):
    for i in range(min(node.get_child_count(), 600)):
        child = node.get_child_at_index(i)
        if child:
            yield child


def walk(node, skip=(), depth=0):
    role = node.get_role_name()
    if role in skip or depth > 42:
        return
    yield node, role
    if role != "static":
        for child in children(node):
            yield from walk(child, skip, depth+1)


def cls(node):
    return node.get_attributes().get("class", "").split()


def document_path(doc):
    return path(A.Document.get_document_attributes(doc).get("URI"))


def active_document(pid, width, height):
    win = shared_frame(pid, width, height)
    if not win:
        raise ValueError("window")
    docs = [n for n, role in walk(win, {"landmark", "article", "dialog", "entry", "static"})
            if role == "document web" and document_path(n)]
    if len(docs) != 1:
        raise ValueError("document")
    return docs[0]


def outline(pid, width, height):
    doc = active_document(pid, width, height)
    uri = document_path(doc)
    home = uri in HOME
    chat = nav = form = None
    articles = []
    title = ""
    for n, role in walk(doc, {"static", "article", "list", "paragraph", "entry", "tool bar", "button", "link", "heading", "panel"}):
        if role == "landmark":
            attrs = n.get_attributes()
            if attrs.get("xml-roles") == "navigation" and "dframe-nav-scroll" in cls(n):
                nav = n
            if home and "dframe-pane-primary" in cls(n):
                chat = n
            elif not home and attrs.get("xml-roles") == "main" and attrs.get("id") == "main-content":
                chat = n
        if role == "dialog" and n.get_state_set().contains(A.StateType.SHOWING):
            raise ValueError("dialog")
    if not chat:
        raise ValueError("chat")
    if home:
        # The welcome page has no main-content. Only its primary composer
        # is a reply target. Ignore suggested prompts, cards and side panels.
        docks = [n for n, role in walk(chat, SKIP | {"static","article","button","link","list"})
                 if role == "section" and n.get_attributes().get("id") == "dock"]
        if len(docks) != 1:
            raise ValueError("dock")
        forms = [n for n, role in walk(docks[0], SKIP | {"static","button"})
                 if role == "form" and controls(n)[0] is not None]
        if len(forms) != 1:
            raise ValueError("composer")
        return doc, uri, "", nav, forms[0], []
    # Stop descent at message boundaries; message bodies are read separately.
    todo = [chat]
    while todo:
        n = todo.pop()
        role = n.get_role_name()
        if role == "article":
            if "group/message-row" in cls(n):
                articles.append(n)
        elif role == "form":
            form = n
        elif role not in SKIP | {"static", "button", "link", "heading", "paragraph", "list"}:
            todo.extend(reversed(list(children(n))))
        elif role == "heading" and n.get_attributes().get("tag") == "h2":
            title = n.get_name()[:160]
    return doc, uri, title, nav, form, articles


def nav_links(nav):
    if nav:
        pinned = False
        for n, role in walk(nav, {"button", "static", "dialog"}):
            if role == "heading":
                pinned = n.get_name() in ("Pinned", "Starred")
            if role != "link":
                continue
            link = n.get_hyperlink()
            url = urlsplit(link.get_uri(0) or "") if link else None
            if not url or url.scheme != "https" or url.netloc != "claude.ai":
                continue
            if url.path in PAGES and not url.query and not url.fragment:
                yield url.path, n, False
                continue
            uri = path(url.geturl())
            if uri and (CHAT.fullmatch(uri) or (uri == "/new" and n.get_name() in ("New", "New chat"))):
                yield uri, n, pinned


def content(node):
    """Plain text only, never inject markup, URLs or input values."""
    role = node.get_role_name()
    a = node.get_attributes()
    if role in SKIP | {"button", "image"} or "sr-only" in a.get("class", "").split():
        return ""
    if role == "static" and not node.get_child_count():
        return node.get_name() or ""
    if a.get("tag") == "br":
        return "\n"
    text = "".join(content(n) for n in children(node))
    if role in ("paragraph", "list item", "heading", "table row") or a.get("tag") in ("pre","blockquote"):
        text += "\n"
    elif role == "table cell":
        text += "\t"
    return text


def message(article):
    parts = []
    user = False
    stack = [article]
    while stack:
        n = stack.pop()
        role = n.get_role_name()
        if role in SKIP | {"button", "heading", "static"}:
            continue
        classes = cls(n)
        if "sr-only" in classes:
            continue
        if "cds-message-bubble" in classes:
            user = True
            text = content(n).strip()
            if text:
                parts.append(["body", text])
        elif "prose" in classes:
            for block in children(n):
                tag = block.get_attributes().get("tag", "")
                kind = "title" if tag in ("h1","h2","h3","h4") else "code" if tag in ("pre","table") else "body"
                text = content(block).strip()
                if text:
                    parts.append([kind, text])
        elif "cds-row-line" in classes:
            action = next((c for c in children(n) if c.get_role_name() == "button" and "cds-row-control" in " ".join(cls(c))), None)
            if action and action.get_name():
                parts.append(["activity", action.get_name()[:180]])
        else:
            stack.extend(reversed(list(children(n))))
    return {"id":token(article.path), "user":user, "parts":parts}


def controls(form):
    editor = send = None
    model = ""
    if form:
        for n, role in walk(form, {"password text","dialog","static"}):
            if role == "entry" and "ProseMirror" in cls(n) and n.get_attributes().get("xml-roles") == "textbox":
                editor = n
            if role == "button":
                name = n.get_name()
                if name.startswith("Model: "):
                    model = name[7:60]
                if name in ("Send", "Send message", "Send reply"):
                    send = n
    return editor, send, model


def read(pid, width, height, xid, revision, previous):
    global _last
    if _last and _last == (revision, previous):
        return 204, b"", None, {}
    doc, uri, title, nav, form, articles = outline(pid, width, height)
    thread = token(uri)
    threads = {}
    pages = []
    new = False
    for link, n, pinned in nav_links(nav):
        if link == "/new":
            new = True
        elif link in PAGES:
            pages.append(link[1:])
        elif n.get_name():
            threads.setdefault(link, {"id":token(link), "title":n.get_name()[:180], "pinned":pinned})
            if link == uri:
                title = n.get_name()[:160]
    editor, _, model = controls(form)
    rows = []
    size = 0
    start = time.monotonic()
    for article in reversed(articles[-80:]):
        row = message(article)
        rows.append(row)
        size += sum(len(t) for _,t in row["parts"])
        if size > 90000 or time.monotonic()-start > 1.3:
            break
    if document_path(doc) != uri:
        raise ValueError("changed")
    out = dict(id=xid, size=[width,height], thread=thread, title=title, pages=pages, isNew=uri in HOME,
               model=model, messages=rows[::-1], threads=list(threads.values()), sidebar=nav is not None,
               hasDraft=bool(editor and draft(editor)),
               canNew=new, canWrite=editor is not None, partial=len(rows)<len(articles))
    blob = json.dumps(out, ensure_ascii=False, separators=(",",":")).encode()
    tag = '"reader-' + hashlib.sha256(blob).hexdigest()[:32] + '"'
    _last = (revision, tag)
    if previous == tag:
        return 204, b"", None, {}
    return 200, blob, "application/json", {"ETag":tag,"X-PV-ID":str(xid)}


def click(n):
    if n and n.get_state_set().contains(A.StateType.ENABLED) and n.get_n_actions() and A.Action.do_action(n, 0):
        return
    raise ValueError("control")


def draft(editor):
    # Chromium puts an object placeholder on the editor; inspect paragraph leaves.
    return "\n".join(content(n).rstrip("\n") for n in children(editor)).replace("\u200b", "")


def open_new(pid, width, height, uri, nav):
    if uri in HOME:
        return
    # Keep the phone on its native welcome screen even if the Mac sidebar
    # is collapsed. Only restore a sidebar that we opened ourselves.
    restore = nav is None
    if restore and not set_sidebar(pid, width, height, True):
        raise ValueError("sidebar")
    try:
        for _ in range(12):
            if nav is None:
                time.sleep(.06)
            doc, current, _, nav, _, _ = outline(pid, width, height)
            if current != uri:
                raise ValueError("changed")
            if nav is not None:
                for dest, link, _ in nav_links(nav):
                    if dest == "/new" and document_path(doc) == uri:
                        return click(link)
                break
        raise ValueError("missing")
    finally:
        if restore:
            set_sidebar(pid, width, height, False)


def action(pid, width, height, data, write):
    doc, uri, _, nav, form, _ = outline(pid, width, height)
    if not uri or token(uri) != data.get("thread"):
        raise ValueError("changed")
    if data["action"] == "selectChat":
        if data.get("to") == "new":
            return open_new(pid, width, height, uri, nav)
        for dest, link, _ in nav_links(nav):
            if dest != "/new" and data.get("to") == (dest[1:] if dest in PAGES else token(dest)):
                return click(link)
        raise ValueError("missing")
    editor, _, _ = controls(form)
    text = data.get("text")
    if not editor or draft(editor) or not isinstance(text,str) or not text.strip() or len(text)>128:
        raise ValueError("draft")
    if not editor.grab_focus():
        raise ValueError("focus")
    time.sleep(.05)
    # Drain pending focus events and re-check the editor before typing.
    _, focused_uri, _, _, focused_form, _ = outline(pid, width, height)
    current, _, _ = controls(focused_form)
    if (current != editor or focused_uri != uri or not editor.get_state_set().contains(A.StateType.FOCUSED)
            or document_path(doc) != uri or draft(editor)):
        raise ValueError("focus")
    write(text)
    # Never press Return on an inferred target. Only click a named button if
    # the exact text is in the same focused editor, in the same conversation.
    for _ in range(6):
        time.sleep(.055)
        doc2, uri2, _, _, form2, _ = outline(pid, width, height)
        current, send, _ = controls(form2)
        if uri2 != uri or current != editor or not current.get_state_set().contains(A.StateType.FOCUSED):
            raise ValueError("changed")
        if (send and send.get_state_set().contains(A.StateType.ENABLED)
                and draft(current) == text and document_path(doc2)==uri):
            return click(send)
    raise ValueError("verify")
