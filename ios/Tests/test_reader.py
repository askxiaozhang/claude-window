"""Run in the VM as pureapps. No live windows are read or changed."""
import json
import unittest
from unittest.mock import patch, Mock
import reader


def node(role, *children, **attrs):
    n = Mock()
    n.get_role_name.return_value = role
    n.get_attributes.return_value = attrs
    n.get_child_count.return_value = len(children)
    n.get_child_at_index.side_effect = children.__getitem__
    return n


class ReaderTest(unittest.TestCase):
    def test_home_and_first_message(self):
        editor = node("entry", **{"class":"ProseMirror", "xml-roles":"textbox"})
        model = node("button")
        model.get_name.return_value = "Model: Sonnet"
        form = node("form", editor, model)
        dock = node("section", form, id="dock")
        main = node("landmark", dock, **{"xml-roles":"main"})
        page = node("landmark", main, **{"class":"dframe-pane dframe-pane-primary"})
        chat = "/chat/12345678-1234-1234-1234-123456789abc"
        with patch.object(reader, "active_document", return_value=page) as doc, \
             patch.object(reader, "document_path", return_value="/new") as path:
            status, body, _, headers = reader.read(1, 300, 500, 3, "home", None)
            state = json.loads(body)
            self.assertEqual(status, 200)
            self.assertTrue(state["isNew"] and state["canWrite"])
            self.assertEqual((state["title"], state["model"], state["messages"]), ("", "Sonnet", []))
            self.assertEqual(reader.read(1,300,500,3,"home",headers["ETag"])[0], 204)
            path.return_value = chat
            self.assertRaises(ValueError, reader.outline, 1, 300, 500)
            doc.return_value = node("landmark", form, id="main-content", **{"xml-roles":"main"})
            status, body, _, _ = reader.read(1,300,500,3,"first",headers["ETag"])
            self.assertEqual(status, 200)
            self.assertFalse(json.loads(body)["isNew"])
            self.assertNotEqual(json.loads(body)["thread"], state["thread"])
            write = Mock()
            self.assertRaises(ValueError, reader.action, 1,300,500,
                              dict(action="reply", thread=state["thread"], text="过期"), write)
            write.assert_not_called()

    def test_unrelated_form_or_dialog_is_not_home(self):
        dock = node("section", node("form", node("entry")), id="dock")
        for extra in ([], [node("dialog")]):
            page = node("landmark", dock, *extra, **{"class":"dframe-pane-primary"})
            with patch.object(reader, "active_document", return_value=page), \
                 patch.object(reader, "document_path", return_value="/new"):
                self.assertRaises(ValueError, reader.outline, 1, 300, 500)

    def test_new_from_closed_sidebar(self):
        doc, nav, link = Mock(), Mock(), Mock()
        uri = "/chat/12345678-1234-1234-1234-123456789abc"
        data = dict(action="selectChat", to="new", thread=reader.token(uri))
        for changed in (True, False):
            with patch.object(reader, "outline", side_effect=[
                    (doc, uri, "", None, None, []),
                    (doc, "/" if changed else uri, "", nav, None, [])]), \
                 patch.object(reader, "set_sidebar", return_value=True) as sidebar, \
                 patch.object(reader, "document_path", return_value=uri), \
                 patch.object(reader, "nav_links", return_value=[("/new",link,False)]), \
                 patch.object(reader.time, "sleep"), patch.object(reader, "click") as click:
                if changed:
                    self.assertRaises(ValueError, reader.action, 1,2,3,data,Mock())
                    click.assert_not_called()
                else:
                    reader.action(1,2,3,data,Mock())
                    click.assert_called_once_with(link)
                self.assertEqual([c.args[-1] for c in sidebar.call_args_list], [True, False])

    def test_limited_paths(self):
        chat = "/chat/12345678-1234-1234-1234-123456789abc"
        self.assertEqual(reader.path("https://claude.ai"+chat), chat)
        for url in ("https://claude.ai.example.org"+chat, "https://claude.ai/settings",
                    "http://claude.ai"+chat, "file:///new"):
            self.assertEqual(reader.path(url), "")

    def test_send_checks(self):
        editor, button, doc = Mock(), Mock(), Mock()
        editor.grab_focus.return_value = True
        editor.get_state_set.return_value.contains.return_value = True
        uri = "/new"
        payload = dict(thread=reader.token(uri), text="测试", action="reply")
        context = doc, uri, "", None, Mock(), []
        for existing, after, same, ok in [("草稿","测试",True,False),
                                         ("","不同内容",True,False),
                                         ("","测试",False,False),
                                         ("","测试",True,True)]:
            write = Mock()
            with patch.object(reader, "outline", return_value=context), \
                 patch.object(reader, "controls", return_value=(editor, button, "")), \
                 patch.object(reader, "document_path", return_value=uri), \
                 patch.object(reader.time, "sleep"), \
                 patch.object(reader, "draft", side_effect=[existing,""]+[after]*6), \
                 patch.object(reader, "click") as click:
                args = (1,2,3,{**payload,"thread":payload["thread"] if same else "old"},write)
                if ok:
                    reader.action(*args)
                    click.assert_called_once_with(button)
                else:
                    self.assertRaises(ValueError, reader.action, *args)
                    click.assert_not_called()
                self.assertEqual(write.call_count, int(not existing and same))

    def test_changed_editor_or_thread_during_focus(self):
        editor, button, doc = Mock(), Mock(), Mock()
        context = doc, "/new", "", None, Mock(), []
        payload = dict(thread=reader.token("/new"), text="测试", action="reply")
        for uri, current in [("/new", Mock()), ("/", editor)]:
            focused = doc, uri, "", None, Mock(), []
            write = Mock()
            with patch.object(reader, "outline", side_effect=[context, focused]), \
                 patch.object(reader, "controls", side_effect=[(editor, button, ""), (current, button, "")]), \
                 patch.object(reader.time, "sleep"), \
                 patch.object(reader, "draft", return_value=""), \
                 patch.object(reader, "click") as click:
                self.assertRaisesRegex(ValueError, "focus", reader.action, 1, 2, 3, payload, write)
                write.assert_not_called()
                click.assert_not_called()


if __name__ == "__main__":
    unittest.main()
