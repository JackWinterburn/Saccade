# Databases and AI access

A database is a set of items that can be seen as a table, a list, a board or a calendar. It lives on its own, beside the notes and not among them. Any number of documents can show it, and all of them read and write the same items.

## What people see

- **A Databases section in the sidebar**, with a screen for each database. They never show up in All notes or in folders.
- **`/database` in a document** puts one in: an existing one, or a new one. A new one is in the sidebar as well.
- **The items are shared; how they're shown isn't.** Each place has its own view, sorting and filter. The database's own screen has one too.
- **Adding follows the filter.** An item added where only `#physics` shows gets that tag.
- **One line is enough.** `Lab report fri #physics` becomes a name, a date and a tag, and shows what it understood before it's added.
- **Any item opens as a page**, which is an ordinary document: photos, drawings and all.
- **Taking it out of a document** leaves the database as it was. Deleted items and databases go to Recently deleted.

A new database has Name, Status, Date and Tags. Other fields are text, number, choice, several choices, date, tick box, web link and link to a note.

## How it's stored

```
<library>/databases/<id>/database.json     name, icon, fields, how its own screen shows it
<library>/databases/<id>/items/<id>.json   one item: the value of each field
<library>/<item id>/                       its page, once something is written in it: a note like any other, marked as an item's
```

- **A file for each item**, so changes to different items never meet.
- **A date on each value**, so two devices can change different fields of one item. If both change the same one, the later change stands.
- **Deleted things leave a marker**, so a device that was offline can't bring them back.
- **Choices are stored by id**, so renaming one doesn't touch the items.
- **A block in a document** holds the database's id and how to show it there, and nothing else.

Deleting a database or an item sets a mark in its file, and Recently deleted lists it. Deleting it for good empties the file but keeps the marker.

## In the app

| Type | What it does |
| --- | --- |
| `Database`, `DatabaseItem` | What's stored, and how two copies are merged |
| `Databases` | The library's databases, in memory and on disk. Every screen and document reads from here, so a change shows in all of them at once. |
| `DatabaseDraft` | A database while it's being changed. Every change goes through one, in `Databases.change`, which is what lets it be undone. |
| `Arrangement` | How one place shows the items: layout, order, filters, hidden fields, column widths |
| `DatabasePlace` | One place that shows a database: its own screen, a document, or an item's sheet |
| `QuickAdd` | Reads a line such as `Lab report fri #physics` |
| `DatabaseEmbed`, `DatabaseBlock` | The block in a document |

- **Undo belongs to the place.** In a document, changing an item is a step in that document's history. On a database's own screen it has a history of its own. Undoing puts back only the values that the change set, and leaves anything changed since.
- **`LineField`** is a UIKit field, used wherever one thing is typed after another. SwiftUI's lets go of the keyboard at Return, which loses whatever is typed next.
- **On paper** a database is always a table, with the items and fields that show in that document. Markdown gets the same table.

## AI access

`LibraryTools` is the only way that anything outside the app's own screens reads or changes the library. It speaks in names and plain values, such as `Status: Doing`, and says what the choices are when it's given one that doesn't exist. Two things use it:

- **Shortcuts and Siri**, through `Intents`: Add to Database, New Document, Add to Document and Search Saccade.
- **AI apps**, through `AssistantServer`, on the Mac only. It's an [MCP](https://modelcontextprotocol.io) server over HTTP at `127.0.0.1:7352/mcp`. `AssistantProtocol` lists its tools.

What keeps it safe:

- **It's off until it's turned on**, in **Settings > AI apps**.
- **It answers only this computer**, and only with its key. It refuses anything sent by a web page.
- **It sees only what's allowed:** chosen folders or all notes, databases or not, and with or without making changes.
- **Notes are read and written as Markdown**, a block at a time, so whatever isn't being changed stays exactly as it is.
- **Every change is recorded** in `AssistantHistory`, with which app made it and what was there before. The document or database shows it with **Keep** and **Undo**. The record stays on that Mac.
- **Nothing can be deleted for good.** Deleting moves things to Recently deleted.

## Left out for now

Formulas, links between databases and totals; databases on pages, whiteboards and PDFs; reading handwriting for search.
