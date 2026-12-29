# Databases: the plan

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

## One set of actions

`LibraryActions` is the only way that anything outside the app's own screens reads or changes the library: search, read, add, change, undo. Shortcuts and Siri use it, and so does the MCP server for AI apps. It speaks in names and plain values, such as `Status: Doing`, and says what the choices are when it's given one that doesn't exist.

- **Notes are read and written as Markdown**, a block at a time, so whatever isn't being changed stays exactly as it is.
- **Every change made this way is recorded**, with who made it and what was there before. The app shows it with Keep and Undo.
- **Nothing can be deleted for good.** Deleting moves things to Recently deleted.
- **It's off until it's turned on**, in Settings on the Mac. It answers only this computer, only with its key, and only about the folders chosen.

## Order of work

1. Drawings in documents get the same tools as notebooks. Not part of databases, and on a branch of its own.
2. Storage, merging and the actions, with tests and no screens.
3. Table and list, in their own section and inside documents.
4. Board and calendar.
5. AI access: Shortcuts, the MCP server, recorded changes, and searching the words in PDFs.

## Left out for now

Formulas, links between databases and totals; databases on pages, whiteboards and PDFs; reading handwriting for search.
