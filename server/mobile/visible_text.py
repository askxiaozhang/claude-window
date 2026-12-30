"""Plain text and geometry for visible, non-editable lines in the shared window."""
import time

import gi
gi.require_version("Atspi", "2.0")
from gi.repository import Atspi as A, GLib

A.set_timeout(120, 240)
COORD = A.CoordType.WINDOW


def shared_frame(pid, width, height):
    context = GLib.MainContext.default()
    for _ in range(40):
        if not context.iteration(False):
            break
    root = A.get_desktop(0)
    frames = []
    for i in range(root.get_child_count()):
        app = root.get_child_at_index(i)
        if app.get_process_id() != pid:
            continue
        for j in range(app.get_child_count()):
            win = app.get_child_at_index(j)
            if win.get_role() != A.Role.FRAME:
                continue
            box = win.get_extents(COORD)
            if box.width == width and box.height == height:
                frames.append(win)
    return frames[0] if len(frames) == 1 else None


def set_sidebar(pid, width, height, opened):
    """Only press the named toolbar toggle, never a guessed X11 location."""
    win = shared_frame(pid, width, height)
    if win is None:
        return False
    deadline = time.monotonic() + .4
    stack = [win]
    while stack and time.monotonic() < deadline:
        node = stack.pop()
        role = node.get_role()
        if role in (A.Role.DIALOG, A.Role.ENTRY, A.Role.PASSWORD_TEXT):
            continue
        if role == A.Role.PUSH_BUTTON:
            box = node.get_extents(COORD)
            if not (0 <= box.x < 110 and 0 <= box.y < 40 and 12 <= box.width <= 64):
                continue
            name = node.get_name()
            if name not in ('Show sidebar', 'Hide sidebar'):
                continue
            if (name == 'Hide sidebar') == opened:
                return True
            if node.get_state_set().contains(A.StateType.SHOWING) and node.get_n_actions():
                return A.Action.do_action(node, 0)
            return False
        stack.extend(node.get_child_at_index(i) for i in reversed(range(min(node.get_child_count(), 80))))
    return False


def visible_lines(pid, width, height, regions=None):
    deadline = time.monotonic() + .34
    win = shared_frame(pid, width, height)
    if win is None:
        return []

    lines = []
    stack = [(win, None)]
    while stack and len(lines) < 180 and time.monotonic() < deadline:
        node, doc = stack.pop()
        role = node.get_role()
        if role in (A.Role.ENTRY, A.Role.PASSWORD_TEXT, A.Role.TEXT, A.Role.DIALOG):
            continue
        if role == A.Role.DOCUMENT_WEB:
            doc = node
        if regions is not None and role == A.Role.LANDMARK:
            box = node.get_extents(COORD)
            kind = node.get_attributes().get('xml-roles')
            if box.height > height*.6 and 0 <= box.x < box.x+box.width <= width:
                if kind == 'complementary' and box.x == 0 and 120 <= box.width < width*.55:
                    regions['sidebar'] = box.width
                if kind == 'main' and 20 <= box.y < 110 and box.width >= 200:
                    regions.setdefault('chat', [box.x, box.x+box.width, box.y])
        if not doc or role != A.Role.STATIC:
            if node.get_child_count():
                stack.extend((node.get_child_at_index(i), doc)
                             for i in reversed(range(min(node.get_child_count(), 500))))
            continue
        state = node.get_state_set()
        if (not state.contains(A.StateType.SHOWING) or not state.contains(A.StateType.VISIBLE)
                or state.contains(A.StateType.EDITABLE) or not node.get_text_iface()):
            continue
        box = node.get_extents(COORD)
        if box.y >= height or box.y+box.height <= 0 or box.width <= 0:
            continue
        total, pos = node.get_character_count(), 0
        while pos < total and time.monotonic() < deadline:
            line = node.get_string_at_offset(pos, A.TextGranularity.LINE)
            if not line or line.end_offset <= pos:
                break
            pos = line.end_offset
            rect = node.get_range_extents(line.start_offset, pos, COORD)
            x, y, w, h = rect.x, rect.y, rect.width, rect.height
            if not (0 <= x < x+w <= width and 0 <= y < y+h <= height and 8 <= h <= 40):
                continue
            text = (line.content or '').rstrip('\r\n')
            if not text.strip() or len(text)>350 or '\ufffc' in text:
                continue
            # Exclude material hidden under menus, clipped scroll regions and overlays.
            cx, cy = x+w//2, y+h//2
            hit = doc.get_accessible_at_point(cx, cy, COORD)
            if hit != node:
                # Chromium can return the previous hit while updating its cache.
                time.sleep(.003)
                hit = doc.get_accessible_at_point(cx, cy, COORD)
                if hit != node and not (hit and hit.get_role() == A.Role.STATIC
                                        and hit.get_parent() == node and hit.get_name() == text):
                    continue
            lines.append([x, y, w, h, text])
    return lines
