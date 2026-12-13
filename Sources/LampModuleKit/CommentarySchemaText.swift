// Generated from Schemas/commentary_schema.json; held equal to it by
// CommentarySchemaTests. Edit the schema, not this.

enum CommentarySchemaText {
    static let json = ##"""
{
  "$schema": "http://json-schema.org/draft-07/schema#",
  "$id": "commentary-schema-v2.3",
  "title": "Bible Commentary Schema",
  "description": "Schema for Bible commentaries. Version 2.3 adds bodies as blocks (the book schema's, closed), media, front matter as sections, declared ids and links; each 2.3 unit is read whole or refused. Version 2.2 and earlier are read as they always were.",
  "type": "object",
  "properties": {
    "meta": {
      "type": "object",
      "description": "Module metadata - harmonized with lexicon schema v2.0",
      "properties": {
        "schemaVersion": {
          "type": "string",
          "enum": [
            "1.0",
            "2.0",
            "2.1",
            "2.2",
            "2.3"
          ],
          "description": "Schema version"
        },
        "id": {
          "type": "string",
          "description": "Unique module identifier (e.g., NIC_Matt)"
        },
        "type": {
          "type": "string",
          "enum": [
            "dictionary",
            "commentary"
          ],
          "default": "commentary"
        },
        "name": {
          "type": "string",
          "description": "Full module name"
        },
        "description": {
          "type": "string",
          "description": "Module description"
        },
        "seriesAbbrev": {
          "type": "string",
          "description": "Short series identifier (e.g., NIC)"
        },
        "seriesFull": {
          "type": "string",
          "description": "Full series name (e.g., New International Commentary)"
        },
        "title": {
          "type": "string"
        },
        "author": {
          "type": "string"
        },
        "editor": {
          "type": "string"
        },
        "publisher": {
          "type": "string"
        },
        "year": {
          "type": "integer"
        }
      },
      "required": [
        "schemaVersion",
        "seriesAbbrev",
        "seriesFull"
      ],
      "anyOf": [
        {
          "required": [
            "title"
          ]
        },
        {
          "required": [
            "name"
          ]
        }
      ],
      "$comment": "A volume is shown by its title, or by its name where it has none"
    },
    "book": {
      "type": "string",
      "description": "Bible book abbreviation (e.g., Matt, Gen)"
    },
    "bookNumber": {
      "type": "integer",
      "description": "Canonical book number (1-66, Genesis=1, Revelation=66)"
    },
    "abbreviations": {
      "type": "array",
      "items": {
        "$ref": "#/definitions/abbreviation"
      },
      "description": "List of abbreviations used in this commentary"
    },
    "frontMatter": {
      "type": "object",
      "description": "Before 2.3, the 2.2 object; in 2.3, its sections alone."
    },
    "chapters": {
      "type": "array"
    },
    "sourceVolumes": {
      "type": "array",
      "items": {
        "type": "object"
      },
      "description": "Published-volume metadata, read when the module is built to check its volume details (compiled volumes and split volumes keep separate source identities); not stored in the module."
    },
    "footnotes": {
      "type": "array",
      "description": "The volume's notes, each defined once."
    },
    "indices": {
      "type": "object",
      "description": "Optional indices for quick lookup",
      "properties": {
        "content": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/contentBlock"
          },
          "description": "Source-tracked printed indexes; retain page numbers, never invent scripture hyperlinks or last-verse commentary."
        },
        "subjects": {
          "type": "object",
          "additionalProperties": {
            "type": "array",
            "items": {
              "type": "string",
              "description": "References like '1:1', '2:3-5'"
            }
          }
        },
        "authors": {
          "type": "object",
          "additionalProperties": {
            "type": "array",
            "items": {
              "type": "string"
            }
          }
        },
        "scriptures": {
          "type": "object",
          "additionalProperties": {
            "type": "array",
            "items": {
              "type": "string"
            }
          }
        },
        "greekWords": {
          "type": "object",
          "additionalProperties": {
            "type": "array",
            "items": {
              "type": "string"
            }
          }
        },
        "hebrewWords": {
          "type": "object",
          "additionalProperties": {
            "type": "array",
            "items": {
              "type": "string"
            }
          }
        }
      }
    },
    "media": {
      "description": "2.3: the pictures and sounds the volume's blocks name, each by one plain name; the files are kept outside the module."
    },
    "extraction": {
      "description": "2.3: how the volume was extracted; sourceTracked, built from source-ordered entries."
    }
  },
  "required": [
    "meta",
    "book",
    "bookNumber",
    "chapters"
  ],
  "if": {
    "required": [
      "meta"
    ],
    "properties": {
      "meta": {
        "required": [
          "schemaVersion"
        ],
        "properties": {
          "schemaVersion": {
            "const": "2.3"
          }
        }
      }
    }
  },
  "then": {
    "$ref": "#/definitions/richVolume"
  },
  "else": {
    "$ref": "#/definitions/legacyVolume"
  },
  "definitions": {
    "sourceLocation": {
      "type": "object",
      "properties": {
        "volumeId": {
          "type": "string"
        },
        "sourceFile": {
          "type": "string"
        },
        "lineStart": {
          "type": "integer",
          "minimum": 1
        },
        "lineEnd": {
          "type": "integer",
          "minimum": 1
        },
        "pageStart": {
          "type": [
            "string",
            "null"
          ]
        },
        "pageEnd": {
          "type": [
            "string",
            "null"
          ]
        },
        "textStart": {
          "type": "integer",
          "minimum": 0
        },
        "textEnd": {
          "type": "integer",
          "minimum": 0
        },
        "removedMarkers": {
          "type": "array",
          "items": {
            "type": "object",
            "required": [
              "id",
              "label",
              "sourceStart",
              "sourceEnd"
            ]
          }
        }
      },
      "required": [
        "volumeId",
        "sourceFile",
        "lineStart",
        "lineEnd"
      ]
    },
    "contentBlock": {
      "type": "object",
      "properties": {
        "type": {
          "type": "string",
          "enum": [
            "heading",
            "translation",
            "commentary",
            "paragraph",
            "bibliography",
            "abbreviations",
            "index"
          ]
        },
        "content": {
          "$ref": "#/definitions/annotatedText"
        },
        "source": {
          "$ref": "#/definitions/sourceLocation"
        },
        "sv": {
          "$ref": "#/definitions/verseRef"
        },
        "ev": {
          "$ref": "#/definitions/verseRef"
        },
        "classification": {
          "type": "object"
        },
        "displayPrefixLength": {
          "type": "integer",
          "minimum": 0,
          "description": "Printed verse label retained canonically; trim in reader projections and adjust code-point offsets."
        },
        "sourceChapter": {
          "type": "integer",
          "minimum": 1
        }
      },
      "required": [
        "type",
        "content",
        "source"
      ]
    },
    "annotation": {
      "type": "object",
      "description": "Inline annotation within text",
      "properties": {
        "type": {
          "type": "string",
          "enum": [
            "footnote",
            "scripture",
            "strongs",
            "greek",
            "hebrew",
            "crossref",
            "abbrev",
            "page",
            "lexicon-ref",
            "bold",
            "italic"
          ],
          "description": "bold and italic mark the printed emphasis of the text they span"
        },
        "start": {
          "type": "integer",
          "description": "Character offset start position"
        },
        "end": {
          "type": "integer",
          "description": "Character offset end position"
        },
        "id": {
          "type": "string",
          "description": "Reference ID (footnote number, strongs key, etc.)"
        },
        "text": {
          "type": "string",
          "description": "The annotated text itself"
        },
        "implicit": {
          "type": "boolean",
          "description": "True if this was an implicit reference (e.g., 'v. 5' or '7:21, 28') rather than explicit (e.g., 'Rom 10:5')"
        },
        "data": {
          "type": "object",
          "description": "Additional data depending on annotation type",
          "properties": {
            "sv": {
              "type": "integer",
              "description": "Start verse ref (BBCCCVVV) for scripture annotations"
            },
            "ev": {
              "type": "integer",
              "description": "End verse ref (BBCCCVVV) for scripture ranges"
            },
            "refs": {
              "type": "array",
              "description": "Array of discrete verse references for comma-separated lists like '7:21, 28'",
              "items": {
                "type": "object",
                "properties": {
                  "sv": {
                    "type": "integer",
                    "description": "Start verse ref (BBCCCVVV)"
                  },
                  "ev": {
                    "type": "integer",
                    "description": "End verse ref (BBCCCVVV) for ranges within the list"
                  }
                },
                "required": [
                  "sv"
                ]
              }
            },
            "strongs": {
              "type": "string",
              "description": "Strong's number (e.g., G1080, H1234)"
            },
            "lexiconId": {
              "type": "string",
              "description": "Cross-reference to another lexicon entry (e.g., BDB123)"
            },
            "transliteration": {
              "type": "string"
            },
            "expansion": {
              "type": "string",
              "description": "Expanded form of abbreviation"
            },
            "pageNum": {
              "type": "string"
            }
          }
        }
      },
      "required": [
        "type",
        "start",
        "end"
      ]
    },
    "annotatedText": {
      "type": "object",
      "description": "Text content with annotations. Inline footnote numbers are stripped from the text for clean full-text search.",
      "properties": {
        "text": {
          "type": "string",
          "description": "Plain text content (footnote numbers stripped for searchability)"
        },
        "annotations": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/annotation"
          }
        },
        "footnote_refs": {
          "type": "array",
          "description": "References to footnotes, with positions in the clean text where they appear",
          "items": {
            "type": "object",
            "properties": {
              "id": {
                "type": "string",
                "description": "Footnote ID (matches footnotes[].id)"
              },
              "offset": {
                "type": "integer",
                "description": "Character offset in the clean text where this footnote reference belongs"
              }
            },
            "required": [
              "id",
              "offset"
            ]
          }
        }
      },
      "required": [
        "text"
      ]
    },
    "footnote": {
      "type": "object",
      "properties": {
        "id": {
          "type": "string",
          "description": "Footnote identifier (typically a number)"
        },
        "content": {
          "$ref": "#/definitions/annotatedText"
        }
      },
      "required": [
        "id",
        "content"
      ]
    },
    "verseRef": {
      "type": "integer",
      "description": "Numeric verse reference in BBCCCVVV format (book 2 digits, chapter 3 digits, verse 3 digits). E.g., 40001001 = Matt 1:1, 01001001 = Gen 1:1"
    },
    "verseCommentary": {
      "type": "object",
      "description": "Commentary on a specific verse or verse range",
      "properties": {
        "sv": {
          "$ref": "#/definitions/verseRef",
          "description": "Start verse in BBCCCVVV format"
        },
        "ev": {
          "$ref": "#/definitions/verseRef",
          "description": "End verse (optional, for verse ranges)"
        },
        "suffix": {
          "type": "string",
          "description": "For partial verses like 'a', 'b'"
        },
        "translation": {
          "$ref": "#/definitions/annotatedText",
          "description": "Author's translation of the verse(s)"
        },
        "commentary": {
          "$ref": "#/definitions/annotatedText"
        },
        "footnotes": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/footnote"
          }
        }
      },
      "required": [
        "sv"
      ]
    },
    "pericope": {
      "type": "object",
      "description": "A unit/paragraph of text (e.g., 1:1-17)",
      "properties": {
        "id": {
          "type": "string",
          "description": "Pericope identifier like '1:1-17'"
        },
        "title": {
          "type": "string"
        },
        "content": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/contentBlock"
          },
          "description": "Canonical source-ordered blocks for schema 2.2; do not reorder by role or verse."
        },
        "source": {
          "$ref": "#/definitions/sourceLocation"
        },
        "sourceOrder": {
          "type": "integer"
        },
        "footnoteIds": {
          "type": "array",
          "items": {
            "type": "string"
          },
          "description": "Definitions in the top-level footnotes array."
        },
        "sv": {
          "$ref": "#/definitions/verseRef",
          "description": "Start verse of pericope"
        },
        "ev": {
          "$ref": "#/definitions/verseRef",
          "description": "End verse of pericope"
        },
        "introduction": {
          "$ref": "#/definitions/annotatedText",
          "description": "Section introduction before verse commentary"
        },
        "translation": {
          "$ref": "#/definitions/annotatedText",
          "description": "Full translation of the pericope"
        },
        "verses": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/verseCommentary"
          }
        },
        "footnotes": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/footnote"
          },
          "description": "Footnotes for this pericope (shared across verses)"
        }
      },
      "required": [
        "id"
      ]
    },
    "section": {
      "type": "object",
      "description": "Major section of commentary (e.g., 'I. Introducing The Messiah')",
      "properties": {
        "id": {
          "type": "string"
        },
        "title": {
          "type": "string"
        },
        "level": {
          "type": "integer",
          "description": "Nesting level (1=top, 2=sub, etc.)"
        },
        "sv": {
          "$ref": "#/definitions/verseRef",
          "description": "Start verse of section"
        },
        "ev": {
          "$ref": "#/definitions/verseRef",
          "description": "End verse of section"
        },
        "introduction": {
          "$ref": "#/definitions/annotatedText"
        },
        "subsections": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/section"
          }
        },
        "pericopae": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/pericope"
          }
        }
      },
      "required": [
        "id",
        "title"
      ]
    },
    "abbreviation": {
      "type": "object",
      "properties": {
        "abbrev": {
          "type": "string"
        },
        "expansion": {
          "type": "string"
        },
        "category": {
          "type": "string",
          "enum": [
            "publication",
            "bible",
            "apocrypha",
            "pseudepigrapha",
            "patristic",
            "classical",
            "qumran",
            "rabbinic",
            "general"
          ]
        }
      },
      "required": [
        "abbrev",
        "expansion"
      ]
    },
    "chapterCommentary": {
      "type": "object",
      "description": "Commentary for a single chapter",
      "properties": {
        "chapter": {
          "type": "integer"
        },
        "introduction": {
          "$ref": "#/definitions/annotatedText"
        },
        "sections": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/section"
          },
          "description": "For complex commentaries with hierarchical sections"
        },
        "pericopae": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/pericope"
          },
          "description": "For commentaries organized by passage units"
        },
        "verses": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/verseCommentary"
          },
          "description": "For simple verse-by-verse commentaries (use this OR sections/pericopae)"
        },
        "footnotes": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/footnote"
          },
          "description": "Chapter-level footnotes (for simple commentaries)"
        }
      },
      "required": [
        "chapter"
      ]
    },
    "blockVerseRef": {
      "type": "integer",
      "minimum": 1001001,
      "description": "Numeric verse reference in BBCCCVVV format (for example, 40001001 for Matthew 1:1)."
    },
    "blockVerseRange": {
      "type": "object",
      "properties": {
        "sv": {
          "$ref": "#/definitions/blockVerseRef",
          "description": "Start verse reference"
        },
        "ev": {
          "$ref": "#/definitions/blockVerseRef",
          "description": "Optional end verse reference"
        },
        "label": {
          "type": "string",
          "description": "Optional human-readable reference"
        }
      },
      "required": [
        "sv"
      ],
      "additionalProperties": false
    },
    "blockAnnotation": {
      "type": "object",
      "description": "An inline annotation. start and end are Unicode scalar (code point) offsets into the annotated text, not UTF-16 units or grapheme clusters.",
      "properties": {
        "type": {
          "type": "string",
          "enum": [
            "scripture",
            "strongs",
            "greek",
            "hebrew",
            "link",
            "emphasis",
            "quote",
            "footnote",
            "page",
            "media",
            "smallcaps",
            "superscript",
            "bold",
            "italic"
          ],
          "description": "The book's types, and bold and italic: a commentary's spellings of its styles, as types of their own."
        },
        "start": {
          "type": "integer",
          "minimum": 0
        },
        "end": {
          "type": "integer",
          "minimum": 0
        },
        "text": {
          "type": "string"
        },
        "data": {
          "type": "object",
          "properties": {
            "sv": {
              "$ref": "#/definitions/blockVerseRef"
            },
            "ev": {
              "$ref": "#/definitions/blockVerseRef"
            },
            "refs": {
              "type": "array",
              "items": {
                "$ref": "#/definitions/blockVerseRange"
              }
            },
            "strongs": {
              "type": "string"
            },
            "url": {
              "type": "string",
              "format": "uri"
            },
            "style": {
              "type": "string",
              "enum": [
                "bold",
                "italic",
                "underline"
              ]
            },
            "source": {
              "type": "string"
            },
            "footnoteId": {
              "type": "string"
            },
            "pageNum": {
              "type": [
                "string",
                "integer"
              ],
              "description": "The page number printed in the source (a roman numeral string for front matter). A page outside any printed sequence has no page annotation."
            },
            "mediaId": {
              "type": "string"
            },
            "mediaType": {
              "type": "string",
              "enum": [
                "image",
                "audio"
              ]
            },
            "target": {
              "$ref": "#/definitions/linkTarget",
              "description": "On link: where it goes. On scripture: the note on that passage, which a reader that knows no targets opens as the passage."
            }
          },
          "additionalProperties": false
        }
      },
      "required": [
        "type",
        "start",
        "end"
      ],
      "allOf": [
        {
          "description": "Only a link or a scripture annotation is followed to a target.",
          "if": {
            "not": {
              "properties": {
                "type": {
                  "enum": [
                    "link",
                    "scripture"
                  ]
                }
              }
            }
          },
          "then": {
            "properties": {
              "data": {
                "not": {
                  "required": [
                    "target"
                  ]
                }
              }
            }
          }
        },
        {
          "description": "A scripture annotation carrying a target keeps its own passage, which a reader that knows no targets opens.",
          "if": {
            "properties": {
              "type": {
                "const": "scripture"
              },
              "data": {
                "required": [
                  "target"
                ]
              }
            },
            "required": [
              "data"
            ]
          },
          "then": {
            "properties": {
              "data": {
                "anyOf": [
                  {
                    "required": [
                      "sv"
                    ]
                  },
                  {
                    "required": [
                      "refs"
                    ],
                    "properties": {
                      "refs": {
                        "minItems": 1
                      }
                    }
                  }
                ],
                "properties": {
                  "target": {
                    "required": [
                      "sv"
                    ],
                    "description": "A scripture annotation's note is a commentary's, on a passage."
                  }
                }
              }
            }
          }
        },
        {
          "$comment": "commentary",
          "if": {
            "required": [
              "type"
            ],
            "properties": {
              "type": {
                "const": "footnote"
              }
            }
          },
          "then": {
            "required": [
              "data"
            ],
            "properties": {
              "data": {
                "required": [
                  "footnoteId"
                ],
                "properties": {
                  "footnoteId": {
                    "minLength": 1
                  }
                }
              }
            }
          }
        },
        {
          "$comment": "commentary",
          "if": {
            "required": [
              "type"
            ],
            "properties": {
              "type": {
                "const": "media"
              }
            }
          },
          "then": {
            "required": [
              "data"
            ],
            "properties": {
              "data": {
                "required": [
                  "mediaId"
                ],
                "properties": {
                  "mediaId": {
                    "minLength": 1
                  }
                }
              }
            }
          }
        },
        {
          "$comment": "commentary",
          "properties": {
            "start": {
              "maximum": 2147483647
            },
            "end": {
              "maximum": 2147483647
            },
            "data": {
              "dependencies": {
                "ev": [
                  "sv"
                ]
              }
            }
          }
        }
      ],
      "additionalProperties": false
    },
    "blockFootnoteReference": {
      "type": "object",
      "properties": {
        "id": {
          "type": "string",
          "minLength": 1
        },
        "offset": {
          "type": "integer",
          "minimum": 0,
          "description": "Unicode scalar (code point) offset into the annotated text."
        }
      },
      "required": [
        "id",
        "offset"
      ],
      "additionalProperties": false
    },
    "blockText": {
      "type": "object",
      "description": "Plain text plus offset-based annotations and footnote markers.",
      "properties": {
        "text": {
          "type": "string"
        },
        "annotations": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/blockAnnotation"
          }
        },
        "footnote_refs": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/blockFootnoteReference"
          }
        }
      },
      "required": [
        "text"
      ],
      "additionalProperties": false
    },
    "blockTextValue": {
      "oneOf": [
        {
          "type": "string"
        },
        {
          "$ref": "#/definitions/blockText"
        }
      ]
    },
    "blockListItem": {
      "type": "object",
      "properties": {
        "content": {
          "$ref": "#/definitions/blockText"
        },
        "label": {
          "type": "string",
          "minLength": 1,
          "description": "The mark the source prints for this item (\"1.2.\", \"(a)\"), not repeated in its content. A reader that does not know it numbers or bullets the list itself."
        },
        "children": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/blockListItem"
          }
        }
      },
      "required": [
        "content"
      ],
      "additionalProperties": false
    },
    "blockTableCell": {
      "type": "object",
      "description": "One cell in a table, positioned by its zero-based column index.",
      "properties": {
        "content": {
          "$ref": "#/definitions/blockText"
        },
        "column": {
          "type": "integer",
          "minimum": 0
        },
        "header": {
          "type": "boolean",
          "default": false
        },
        "colSpan": {
          "type": "integer",
          "minimum": 1,
          "default": 1
        },
        "rowSpan": {
          "type": "integer",
          "minimum": 1,
          "default": 1
        },
        "align": {
          "type": "string",
          "enum": [
            "left",
            "center",
            "right"
          ]
        },
        "label": {
          "type": "string",
          "description": "Opaque: cells sharing a label may be drawn alike, and a legend names them."
        }
      },
      "required": [
        "content",
        "column"
      ],
      "additionalProperties": false
    },
    "blockTableRow": {
      "type": "object",
      "properties": {
        "cells": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/blockTableCell"
          }
        },
        "label": {
          "type": "string",
          "description": "Opaque: rows sharing a label may be drawn alike, and a legend names them."
        }
      },
      "required": [
        "cells"
      ],
      "additionalProperties": false
    },
    "blockLegendEntry": {
      "type": "object",
      "properties": {
        "label": {
          "type": "string",
          "minLength": 1
        },
        "title": {
          "type": "string",
          "minLength": 1
        }
      },
      "required": [
        "label",
        "title"
      ],
      "additionalProperties": false
    },
    "blockFigureChild": {
      "description": "A block inside a figure: a picture, paragraph, list, table or heading. Never another figure.",
      "allOf": [
        {
          "$ref": "#/definitions/block"
        },
        {
          "properties": {
            "type": {
              "enum": [
                "image",
                "paragraph",
                "list",
                "table",
                "heading"
              ]
            },
            "children": {
              "maxItems": 0
            }
          }
        }
      ]
    },
    "block": {
      "type": "object",
      "description": "A display block within a section.",
      "properties": {
        "type": {
          "type": "string",
          "enum": [
            "paragraph",
            "list",
            "blockquote",
            "heading",
            "table",
            "image",
            "audio",
            "thematic-break",
            "figure"
          ]
        },
        "content": {
          "$ref": "#/definitions/blockText"
        },
        "level": {
          "type": "integer",
          "minimum": 1,
          "maximum": 6
        },
        "listType": {
          "type": "string",
          "enum": [
            "bullet",
            "numbered"
          ]
        },
        "items": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/blockListItem"
          }
        },
        "columnCount": {
          "type": "integer",
          "minimum": 1
        },
        "rows": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/blockTableRow"
          }
        },
        "mediaId": {
          "type": "string",
          "description": "ID of an item in the top-level media array"
        },
        "caption": {
          "$ref": "#/definitions/blockTextValue"
        },
        "alignment": {
          "type": "string",
          "enum": [
            "left",
            "center",
            "right",
            "full"
          ]
        },
        "showWaveform": {
          "type": "boolean"
        },
        "autoplay": {
          "type": "boolean"
        },
        "id": {
          "type": "string",
          "minLength": 1,
          "description": "The block's anchor, unique within the module; in a commentary, within the volume."
        },
        "role": {
          "type": "string",
          "description": "What the author calls the block, such as map or chart. Not interpreted."
        },
        "title": {
          "$ref": "#/definitions/blockTextValue",
          "description": "A figure's title."
        },
        "subtitle": {
          "$ref": "#/definitions/blockTextValue",
          "description": "A figure's second line, such as an era or date."
        },
        "children": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/blockFigureChild"
          },
          "description": "A figure's contents, in printed order. A later titled part opens with a heading child."
        },
        "notes": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/blockText"
          },
          "description": "Notes printed under a figure."
        },
        "legend": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/blockLegendEntry"
          },
          "description": "What the labels on a table's rows and cells stand for."
        }
      },
      "required": [
        "type"
      ],
      "allOf": [
        {
          "if": {
            "properties": {
              "type": {
                "enum": [
                  "paragraph",
                  "blockquote",
                  "heading"
                ]
              }
            }
          },
          "then": {
            "required": [
              "content"
            ]
          }
        },
        {
          "if": {
            "properties": {
              "type": {
                "const": "list"
              }
            }
          },
          "then": {
            "required": [
              "listType",
              "items"
            ]
          }
        },
        {
          "if": {
            "properties": {
              "type": {
                "const": "table"
              }
            }
          },
          "then": {
            "required": [
              "columnCount",
              "rows"
            ]
          }
        },
        {
          "if": {
            "properties": {
              "type": {
                "enum": [
                  "image",
                  "audio"
                ]
              }
            }
          },
          "then": {
            "required": [
              "mediaId"
            ]
          }
        },
        {
          "if": {
            "properties": {
              "type": {
                "const": "heading"
              }
            }
          },
          "then": {
            "required": [
              "level"
            ]
          }
        },
        {
          "if": {
            "properties": {
              "type": {
                "const": "figure"
              }
            }
          },
          "then": {
            "required": [
              "children"
            ]
          },
          "else": {
            "properties": {
              "children": {
                "maxItems": 0
              }
            }
          }
        },
        {
          "$comment": "commentary",
          "if": {
            "required": [
              "type"
            ],
            "properties": {
              "type": {
                "enum": [
                  "image",
                  "audio"
                ]
              }
            }
          },
          "then": {
            "properties": {
              "mediaId": {
                "minLength": 1
              }
            }
          },
          "else": {
            "not": {
              "required": [
                "mediaId"
              ],
              "properties": {
                "mediaId": {
                  "minLength": 1
                }
              }
            }
          }
        }
      ],
      "additionalProperties": false
    },
    "linkVerse": {
      "type": "integer",
      "description": "A verse a link names, as BBCCCVVV: in a Bible book (1 to 66) and a chapter of it, never chapter 0; verse 0 is a psalm's title. The same bounds LampLinkTarget.destination(in:) holds a target to.",
      "anyOf": [
        {
          "minimum": 1001000,
          "maximum": 1999999
        },
        {
          "minimum": 2001000,
          "maximum": 2999999
        },
        {
          "minimum": 3001000,
          "maximum": 3999999
        },
        {
          "minimum": 4001000,
          "maximum": 4999999
        },
        {
          "minimum": 5001000,
          "maximum": 5999999
        },
        {
          "minimum": 6001000,
          "maximum": 6999999
        },
        {
          "minimum": 7001000,
          "maximum": 7999999
        },
        {
          "minimum": 8001000,
          "maximum": 8999999
        },
        {
          "minimum": 9001000,
          "maximum": 9999999
        },
        {
          "minimum": 10001000,
          "maximum": 10999999
        },
        {
          "minimum": 11001000,
          "maximum": 11999999
        },
        {
          "minimum": 12001000,
          "maximum": 12999999
        },
        {
          "minimum": 13001000,
          "maximum": 13999999
        },
        {
          "minimum": 14001000,
          "maximum": 14999999
        },
        {
          "minimum": 15001000,
          "maximum": 15999999
        },
        {
          "minimum": 16001000,
          "maximum": 16999999
        },
        {
          "minimum": 17001000,
          "maximum": 17999999
        },
        {
          "minimum": 18001000,
          "maximum": 18999999
        },
        {
          "minimum": 19001000,
          "maximum": 19999999
        },
        {
          "minimum": 20001000,
          "maximum": 20999999
        },
        {
          "minimum": 21001000,
          "maximum": 21999999
        },
        {
          "minimum": 22001000,
          "maximum": 22999999
        },
        {
          "minimum": 23001000,
          "maximum": 23999999
        },
        {
          "minimum": 24001000,
          "maximum": 24999999
        },
        {
          "minimum": 25001000,
          "maximum": 25999999
        },
        {
          "minimum": 26001000,
          "maximum": 26999999
        },
        {
          "minimum": 27001000,
          "maximum": 27999999
        },
        {
          "minimum": 28001000,
          "maximum": 28999999
        },
        {
          "minimum": 29001000,
          "maximum": 29999999
        },
        {
          "minimum": 30001000,
          "maximum": 30999999
        },
        {
          "minimum": 31001000,
          "maximum": 31999999
        },
        {
          "minimum": 32001000,
          "maximum": 32999999
        },
        {
          "minimum": 33001000,
          "maximum": 33999999
        },
        {
          "minimum": 34001000,
          "maximum": 34999999
        },
        {
          "minimum": 35001000,
          "maximum": 35999999
        },
        {
          "minimum": 36001000,
          "maximum": 36999999
        },
        {
          "minimum": 37001000,
          "maximum": 37999999
        },
        {
          "minimum": 38001000,
          "maximum": 38999999
        },
        {
          "minimum": 39001000,
          "maximum": 39999999
        },
        {
          "minimum": 40001000,
          "maximum": 40999999
        },
        {
          "minimum": 41001000,
          "maximum": 41999999
        },
        {
          "minimum": 42001000,
          "maximum": 42999999
        },
        {
          "minimum": 43001000,
          "maximum": 43999999
        },
        {
          "minimum": 44001000,
          "maximum": 44999999
        },
        {
          "minimum": 45001000,
          "maximum": 45999999
        },
        {
          "minimum": 46001000,
          "maximum": 46999999
        },
        {
          "minimum": 47001000,
          "maximum": 47999999
        },
        {
          "minimum": 48001000,
          "maximum": 48999999
        },
        {
          "minimum": 49001000,
          "maximum": 49999999
        },
        {
          "minimum": 50001000,
          "maximum": 50999999
        },
        {
          "minimum": 51001000,
          "maximum": 51999999
        },
        {
          "minimum": 52001000,
          "maximum": 52999999
        },
        {
          "minimum": 53001000,
          "maximum": 53999999
        },
        {
          "minimum": 54001000,
          "maximum": 54999999
        },
        {
          "minimum": 55001000,
          "maximum": 55999999
        },
        {
          "minimum": 56001000,
          "maximum": 56999999
        },
        {
          "minimum": 57001000,
          "maximum": 57999999
        },
        {
          "minimum": 58001000,
          "maximum": 58999999
        },
        {
          "minimum": 59001000,
          "maximum": 59999999
        },
        {
          "minimum": 60001000,
          "maximum": 60999999
        },
        {
          "minimum": 61001000,
          "maximum": 61999999
        },
        {
          "minimum": 62001000,
          "maximum": 62999999
        },
        {
          "minimum": 63001000,
          "maximum": 63999999
        },
        {
          "minimum": 64001000,
          "maximum": 64999999
        },
        {
          "minimum": 65001000,
          "maximum": 65999999
        },
        {
          "minimum": 66001000,
          "maximum": 66999999
        }
      ]
    },
    "mediaReference": {
      "type": "object",
      "description": "Reference to an image or audio file packaged with the module.",
      "properties": {
        "id": {
          "type": "string",
          "minLength": 1,
          "maxLength": 255,
          "not": {
            "anyOf": [
              {
                "pattern": "[^A-Za-z0-9._-]"
              },
              {
                "pattern": "^\\."
              }
            ]
          },
          "description": "One plain name: ASCII letters, digits, '.', '_' and '-', not starting with '.', 255 bytes at most, in no folder."
        },
        "type": {
          "type": "string",
          "enum": [
            "image",
            "audio"
          ]
        },
        "filename": {
          "type": "string",
          "minLength": 1,
          "maxLength": 255,
          "not": {
            "anyOf": [
              {
                "pattern": "[^A-Za-z0-9._-]"
              },
              {
                "pattern": "^\\."
              }
            ]
          },
          "description": "One plain name: ASCII letters, digits, '.', '_' and '-', not starting with '.', 255 bytes at most, in no folder."
        },
        "mimeType": {
          "type": "string",
          "minLength": 1
        },
        "size": {
          "type": "integer",
          "minimum": 0,
          "description": "File size in bytes"
        },
        "width": {
          "type": "integer",
          "minimum": 1,
          "description": "Image width in pixels"
        },
        "height": {
          "type": "integer",
          "minimum": 1,
          "description": "Image height in pixels"
        },
        "duration": {
          "type": "number",
          "minimum": 0,
          "description": "Audio duration in seconds"
        },
        "waveform": {
          "type": "array",
          "items": {
            "type": "number",
            "minimum": 0,
            "maximum": 1
          },
          "description": "Normalized audio waveform samples"
        },
        "transcription": {
          "type": "string"
        },
        "alt": {
          "type": "string",
          "description": "Accessible alternative text for an image"
        },
        "created": {
          "type": "integer",
          "description": "Unix timestamp when the media was added"
        }
      },
      "required": [
        "id",
        "type",
        "filename",
        "mimeType"
      ],
      "additionalProperties": false
    },
    "linkTarget": {
      "type": "object",
      "description": "An omitted kind means commentary. A target can name a passage or front matter in this or another commentary, a book section or a dictionary entry.",
      "properties": {
        "kind": {
          "type": "string",
          "enum": [
            "commentary",
            "book",
            "dictionary"
          ],
          "description": "Omitted: the kind of the module the link is in."
        },
        "module": {
          "type": "string",
          "minLength": 1,
          "description": "The target module's declared ID; a commentary's series ID. Omitted: this module."
        },
        "sv": {
          "$ref": "#/definitions/linkVerse"
        },
        "ev": {
          "$ref": "#/definitions/linkVerse"
        },
        "suffix": {
          "type": "string"
        },
        "unit": {
          "type": "string",
          "minLength": 1,
          "description": "Commentary, with sv: the declared ID of a section or pericope starting at sv. Omitted: the note on the passage."
        },
        "book": {
          "type": "integer",
          "minimum": 1,
          "maximum": 66,
          "description": "Commentary front matter: the volume's Bible book."
        },
        "section": {
          "type": "string",
          "minLength": 1,
          "description": "A book's section ID, or with book a commentary volume's front-matter section."
        },
        "anchor": {
          "type": "string",
          "minLength": 1,
          "description": "A block id inside the unit, section or article."
        },
        "entry": {
          "type": "string",
          "minLength": 1,
          "description": "A dictionary entry's key."
        }
      },
      "dependencies": {
        "module": [
          "kind"
        ]
      },
      "oneOf": [
        {
          "required": [
            "sv"
          ],
          "properties": {
            "kind": {
              "const": "commentary"
            }
          },
          "not": {
            "anyOf": [
              {
                "required": [
                  "section"
                ]
              },
              {
                "required": [
                  "book"
                ]
              },
              {
                "required": [
                  "entry"
                ]
              }
            ]
          },
          "description": "A commentary passage, in this commentary or, with kind and module, another."
        },
        {
          "required": [
            "book",
            "section"
          ],
          "properties": {
            "kind": {
              "const": "commentary"
            }
          },
          "not": {
            "anyOf": [
              {
                "required": [
                  "sv"
                ]
              },
              {
                "required": [
                  "ev"
                ]
              },
              {
                "required": [
                  "suffix"
                ],
                "properties": {
                  "suffix": {
                    "minLength": 1
                  }
                }
              },
              {
                "required": [
                  "unit"
                ]
              },
              {
                "required": [
                  "entry"
                ]
              }
            ]
          },
          "description": "A commentary volume's front matter, in this commentary or another."
        },
        {
          "required": [
            "section",
            "kind",
            "module"
          ],
          "properties": {
            "kind": {
              "const": "book"
            }
          },
          "not": {
            "anyOf": [
              {
                "required": [
                  "sv"
                ]
              },
              {
                "required": [
                  "ev"
                ]
              },
              {
                "required": [
                  "suffix"
                ],
                "properties": {
                  "suffix": {
                    "minLength": 1
                  }
                }
              },
              {
                "required": [
                  "unit"
                ]
              },
              {
                "required": [
                  "book"
                ]
              },
              {
                "required": [
                  "entry"
                ]
              }
            ]
          },
          "description": "A book module's section: always another module, so named with its kind."
        },
        {
          "required": [
            "entry",
            "kind",
            "module"
          ],
          "properties": {
            "kind": {
              "const": "dictionary"
            }
          },
          "not": {
            "anyOf": [
              {
                "required": [
                  "sv"
                ]
              },
              {
                "required": [
                  "ev"
                ]
              },
              {
                "required": [
                  "suffix"
                ],
                "properties": {
                  "suffix": {
                    "minLength": 1
                  }
                }
              },
              {
                "required": [
                  "unit"
                ]
              },
              {
                "required": [
                  "book"
                ]
              },
              {
                "required": [
                  "section"
                ]
              }
            ]
          },
          "description": "A dictionary entry by key, with an optional anchor in its article."
        }
      ],
      "additionalProperties": false
    },
    "plainAnnotation": {
      "type": "object",
      "description": "Inline annotation within text",
      "properties": {
        "type": {
          "type": "string",
          "enum": [
            "abbrev",
            "bold",
            "crossref",
            "emphasis",
            "footnote",
            "greek",
            "hebrew",
            "italic",
            "lexicon-ref",
            "link",
            "media",
            "page",
            "quote",
            "scripture",
            "smallcaps",
            "strongs",
            "superscript"
          ],
          "description": "bold and italic mark the printed emphasis of the text they span"
        },
        "start": {
          "type": "integer",
          "minimum": 0,
          "maximum": 2147483647
        },
        "end": {
          "type": "integer",
          "minimum": 0,
          "maximum": 2147483647
        },
        "id": {
          "type": "string"
        },
        "text": {
          "type": "string",
          "description": "The annotated text itself"
        },
        "implicit": {
          "type": "boolean",
          "description": "True if this was an implicit reference (e.g., 'v. 5' or '7:21, 28') rather than explicit (e.g., 'Rom 10:5')"
        },
        "data": {
          "type": "object",
          "description": "Additional data depending on annotation type",
          "properties": {
            "sv": {
              "type": "integer",
              "description": "Start verse ref (BBCCCVVV) for scripture annotations"
            },
            "ev": {
              "type": "integer",
              "description": "End verse ref (BBCCCVVV) for scripture ranges"
            },
            "refs": {
              "type": "array",
              "description": "Array of discrete verse references for comma-separated lists like '7:21, 28'",
              "items": {
                "type": "object",
                "properties": {
                  "sv": {
                    "type": "integer",
                    "description": "Start verse ref (BBCCCVVV)"
                  },
                  "ev": {
                    "type": "integer",
                    "description": "End verse ref (BBCCCVVV) for ranges within the list"
                  }
                },
                "required": [
                  "sv"
                ],
                "additionalProperties": false
              }
            },
            "strongs": {
              "type": "string",
              "description": "Strong's number (e.g., G1080, H1234)"
            },
            "lexiconId": {
              "type": "string",
              "description": "Cross-reference to another lexicon entry (e.g., BDB123)"
            },
            "transliteration": {
              "type": "string"
            },
            "expansion": {
              "type": "string",
              "description": "Expanded form of abbreviation"
            },
            "pageNum": {
              "type": "string"
            },
            "mediaId": {
              "type": "string",
              "minLength": 1
            },
            "mediaType": {
              "type": "string",
              "enum": [
                "image",
                "audio"
              ]
            },
            "caption": {
              "type": "string"
            },
            "alignment": {
              "type": "string"
            },
            "unicode": {
              "type": "string"
            },
            "sourceEncoding": {
              "type": "string"
            },
            "style": {
              "type": "string",
              "enum": [
                "bold",
                "italic",
                "underline"
              ]
            },
            "url": {
              "type": "string"
            },
            "source": {
              "type": "string"
            },
            "target": {
              "$ref": "#/definitions/linkTarget"
            },
            "footnoteId": {
              "type": "string",
              "minLength": 1
            }
          },
          "dependencies": {
            "ev": [
              "sv"
            ]
          },
          "additionalProperties": false
        }
      },
      "required": [
        "type",
        "start",
        "end"
      ],
      "additionalProperties": false,
      "allOf": [
        {
          "if": {
            "required": [
              "type"
            ],
            "properties": {
              "type": {
                "const": "footnote"
              }
            }
          },
          "then": {
            "anyOf": [
              {
                "required": [
                  "id"
                ],
                "properties": {
                  "id": {
                    "minLength": 1
                  }
                }
              },
              {
                "required": [
                  "data"
                ],
                "properties": {
                  "data": {
                    "required": [
                      "footnoteId"
                    ]
                  }
                }
              }
            ]
          }
        },
        {
          "if": {
            "not": {
              "required": [
                "type"
              ],
              "properties": {
                "type": {
                  "enum": [
                    "link",
                    "scripture"
                  ]
                }
              }
            }
          },
          "then": {
            "properties": {
              "data": {
                "not": {
                  "required": [
                    "target"
                  ]
                }
              }
            }
          }
        },
        {
          "if": {
            "required": [
              "type",
              "data"
            ],
            "properties": {
              "type": {
                "const": "scripture"
              },
              "data": {
                "required": [
                  "target"
                ]
              }
            }
          },
          "then": {
            "properties": {
              "data": {
                "anyOf": [
                  {
                    "required": [
                      "sv"
                    ]
                  },
                  {
                    "required": [
                      "refs"
                    ],
                    "properties": {
                      "refs": {
                        "minItems": 1
                      }
                    }
                  }
                ],
                "properties": {
                  "target": {
                    "required": [
                      "sv"
                    ]
                  }
                }
              }
            }
          }
        },
        {
          "if": {
            "required": [
              "type"
            ],
            "properties": {
              "type": {
                "const": "media"
              }
            }
          },
          "then": {
            "required": [
              "data"
            ],
            "properties": {
              "data": {
                "required": [
                  "mediaId"
                ]
              }
            }
          }
        }
      ]
    },
    "plainText": {
      "type": "object",
      "description": "A 2.3 unit's plain text: as 2.2's, held to what an older reader reads (Rule B1).",
      "properties": {
        "text": {
          "type": "string",
          "description": "Plain text content (footnote numbers stripped for searchability)"
        },
        "annotations": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/plainAnnotation"
          }
        },
        "footnote_refs": {
          "type": "array",
          "items": {
            "type": "object",
            "properties": {
              "id": {
                "type": "string",
                "minLength": 1
              },
              "offset": {
                "type": "integer",
                "minimum": 0,
                "maximum": 2147483647
              }
            },
            "required": [
              "id",
              "offset"
            ],
            "additionalProperties": false
          }
        }
      },
      "required": [
        "text"
      ],
      "additionalProperties": false
    },
    "richVerseRef": {
      "type": "integer",
      "minimum": 1000000,
      "maximum": 66999999,
      "description": "BBCCCVVV. Builder-only: in the volume's own book and a chapter it has; an end in a later book is allowed."
    },
    "blockList": {
      "type": "array",
      "items": {
        "$ref": "#/definitions/block"
      }
    },
    "richVerse": {
      "type": "object",
      "description": "A 2.3 verse note: its body as blocks or as commentary, not both.",
      "properties": {
        "sv": {
          "$ref": "#/definitions/richVerseRef"
        },
        "ev": {
          "$ref": "#/definitions/richVerseRef"
        },
        "suffix": {
          "type": "string",
          "not": {
            "pattern": "\u0000"
          }
        },
        "title": {
          "type": "string",
          "description": "The printed range, where it is not one run of verses."
        },
        "translation": {
          "$ref": "#/definitions/plainText"
        },
        "commentary": {
          "$ref": "#/definitions/plainText"
        },
        "blocks": {
          "$ref": "#/definitions/blockList"
        }
      },
      "required": [
        "sv"
      ],
      "additionalProperties": false,
      "not": {
        "required": [
          "blocks",
          "commentary"
        ]
      }
    },
    "placedSection": {
      "type": "object",
      "description": "A 2.3 outline section, placed at its own verse: its body as blocks or as introduction, not both.",
      "properties": {
        "id": {
          "type": "string",
          "minLength": 1,
          "not": {
            "pattern": "\u0000"
          },
          "description": "Declared: what a link's unit names it by, once at its verse."
        },
        "title": {
          "type": "string"
        },
        "sv": {
          "$ref": "#/definitions/richVerseRef"
        },
        "ev": {
          "$ref": "#/definitions/richVerseRef"
        },
        "level": {
          "type": "integer",
          "description": "The depth printed; its nesting is the depth shown."
        },
        "introduction": {
          "$ref": "#/definitions/plainText"
        },
        "blocks": {
          "$ref": "#/definitions/blockList"
        },
        "subsections": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/placedSection"
          }
        },
        "pericopae": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/placedPericope"
          }
        }
      },
      "required": [
        "sv"
      ],
      "additionalProperties": false,
      "not": {
        "required": [
          "blocks",
          "introduction"
        ]
      }
    },
    "placedPericope": {
      "type": "object",
      "description": "A 2.3 passage, placed at its own verse: its body as blocks or as commentary, not both.",
      "properties": {
        "id": {
          "type": "string",
          "minLength": 1,
          "not": {
            "pattern": "\u0000"
          },
          "description": "Declared: what a link's unit names it by, once at its verse."
        },
        "title": {
          "type": "string"
        },
        "sv": {
          "$ref": "#/definitions/richVerseRef"
        },
        "ev": {
          "$ref": "#/definitions/richVerseRef"
        },
        "introduction": {
          "$ref": "#/definitions/plainText"
        },
        "translation": {
          "$ref": "#/definitions/plainText"
        },
        "commentary": {
          "$ref": "#/definitions/plainText"
        },
        "blocks": {
          "$ref": "#/definitions/blockList"
        },
        "verses": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/richVerse"
          }
        },
        "source": {
          "$ref": "#/definitions/sourceLocation"
        },
        "sourceChapter": {
          "type": "integer",
          "minimum": 1
        },
        "basis": {
          "type": "string"
        }
      },
      "required": [
        "sv"
      ],
      "additionalProperties": false,
      "not": {
        "required": [
          "blocks",
          "commentary"
        ]
      }
    },
    "placedChapter": {
      "type": "object",
      "properties": {
        "chapter": {
          "type": "integer",
          "minimum": 0,
          "maximum": 150
        },
        "introduction": {
          "$ref": "#/definitions/plainText"
        },
        "sections": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/placedSection"
          }
        },
        "pericopae": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/placedPericope"
          }
        },
        "verses": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/richVerse"
          }
        }
      },
      "required": [
        "chapter"
      ],
      "additionalProperties": false
    },
    "trackedEntry": {
      "type": "object",
      "description": "A 2.3 source-tracked entry, a row of its own: its body as content, or for a commentary, paragraph, bibliography or abbreviations entry, as blocks with no label to trim.",
      "properties": {
        "type": {
          "type": "string",
          "enum": [
            "heading",
            "translation",
            "commentary",
            "paragraph",
            "bibliography",
            "abbreviations"
          ]
        },
        "sv": {
          "$ref": "#/definitions/richVerseRef"
        },
        "ev": {
          "$ref": "#/definitions/richVerseRef"
        },
        "content": {
          "$ref": "#/definitions/plainText"
        },
        "blocks": {
          "$ref": "#/definitions/blockList"
        },
        "displayPrefixLength": {
          "type": "integer",
          "minimum": 0
        },
        "source": {
          "$ref": "#/definitions/sourceLocation"
        },
        "sourceChapter": {
          "type": "integer",
          "minimum": 1
        },
        "classification": {
          "type": "object"
        }
      },
      "required": [
        "type"
      ],
      "additionalProperties": false,
      "oneOf": [
        {
          "required": [
            "content"
          ]
        },
        {
          "required": [
            "blocks"
          ]
        }
      ],
      "allOf": [
        {
          "if": {
            "required": [
              "blocks"
            ]
          },
          "then": {
            "properties": {
              "type": {
                "enum": [
                  "commentary",
                  "paragraph",
                  "bibliography",
                  "abbreviations"
                ]
              }
            },
            "not": {
              "required": [
                "displayPrefixLength"
              ]
            }
          }
        }
      ]
    },
    "trackedPericope": {
      "type": "object",
      "description": "A 2.3 source-tracked passage, built from its entries in printed order.",
      "properties": {
        "id": {
          "type": "string",
          "minLength": 1,
          "not": {
            "pattern": "\u0000"
          }
        },
        "title": {
          "type": "string"
        },
        "sv": {
          "$ref": "#/definitions/richVerseRef"
        },
        "ev": {
          "$ref": "#/definitions/richVerseRef"
        },
        "introduction": {
          "$ref": "#/definitions/plainText"
        },
        "translation": {
          "$ref": "#/definitions/plainText"
        },
        "content": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/trackedEntry"
          }
        },
        "verses": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/richVerse"
          }
        },
        "source": {
          "$ref": "#/definitions/sourceLocation"
        },
        "sourceOrder": {
          "type": "integer"
        },
        "sourceChapter": {
          "type": "integer",
          "minimum": 1
        },
        "basis": {
          "type": "string"
        }
      },
      "additionalProperties": false,
      "not": {
        "required": [
          "content",
          "verses"
        ]
      }
    },
    "trackedChapter": {
      "type": "object",
      "properties": {
        "chapter": {
          "type": "integer",
          "minimum": 0,
          "maximum": 150
        },
        "pericopae": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/trackedPericope"
          }
        }
      },
      "required": [
        "chapter"
      ],
      "additionalProperties": false
    },
    "noScopedNotes": {
      "description": "Rule A: notes are defined once, at the top; none is defined or listed under /chapters.",
      "propertyNames": {
        "not": {
          "enum": [
            "footnotes",
            "footnoteIds"
          ]
        }
      },
      "additionalProperties": {
        "$ref": "#/definitions/noScopedNotes"
      },
      "items": {
        "$ref": "#/definitions/noScopedNotes"
      }
    },
    "citesNoNote": {
      "description": "Cites no note: no marker, and no footnote span, at any depth.",
      "properties": {
        "footnote_refs": {
          "type": "array",
          "maxItems": 0
        },
        "annotations": {
          "type": "array",
          "items": {
            "not": {
              "required": [
                "type"
              ],
              "properties": {
                "type": {
                  "const": "footnote"
                }
              }
            }
          }
        }
      },
      "additionalProperties": {
        "$ref": "#/definitions/citesNoNote"
      },
      "items": {
        "$ref": "#/definitions/citesNoNote"
      }
    },
    "richNote": {
      "type": "object",
      "description": "A 2.3 note, defined once at the top and cited where it is read (Rule A); it cites no note.",
      "properties": {
        "id": {
          "type": "string",
          "minLength": 1
        },
        "content": {
          "allOf": [
            {
              "$ref": "#/definitions/plainText"
            },
            {
              "$ref": "#/definitions/citesNoNote"
            }
          ]
        }
      },
      "required": [
        "id",
        "content"
      ],
      "additionalProperties": false
    },
    "frontMatterSection": {
      "type": "object",
      "description": "A 2.3 front-matter section, a row of its own a link and a search hit name by id.",
      "properties": {
        "id": {
          "type": "string",
          "minLength": 1,
          "not": {
            "pattern": "\u0000"
          }
        },
        "title": {
          "type": "string",
          "pattern": "[^ \\t\\n\\r\\f\\u000B\\u0085\\u00A0\\u1680\\u2000-\\u200A\\u2028\\u2029\\u202F\\u205F\\u3000\\uFEFF\\u0000]",
          "description": "Not blank."
        },
        "blocks": {
          "allOf": [
            {
              "$ref": "#/definitions/blockList"
            },
            {
              "$ref": "#/definitions/citesNoNote"
            }
          ]
        },
        "sections": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/frontMatterSection"
          }
        }
      },
      "required": [
        "id",
        "title"
      ],
      "additionalProperties": false
    },
    "legacyVolume": {
      "description": "A volume before 2.3, read as it always was.",
      "properties": {
        "frontMatter": {
          "type": "object",
          "properties": {
            "text": {
              "type": "string",
              "description": "Readable compatibility projection of the front-matter blocks."
            },
            "content": {
              "type": "array",
              "items": {
                "$ref": "#/definitions/contentBlock"
              }
            },
            "dedication": {
              "type": "string"
            },
            "editorPreface": {
              "$ref": "#/definitions/annotatedText"
            },
            "authorPreface": {
              "$ref": "#/definitions/annotatedText"
            },
            "introduction": {
              "$ref": "#/definitions/annotatedText"
            },
            "bibliography": {
              "type": "array",
              "items": {
                "type": "object",
                "properties": {
                  "subsection": {
                    "type": "string",
                    "description": "Category like 'Commentaries', 'Books', 'Articles'"
                  },
                  "content": {
                    "$ref": "#/definitions/annotatedText"
                  }
                },
                "required": [
                  "subsection",
                  "content"
                ]
              }
            }
          }
        },
        "chapters": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/chapterCommentary"
          }
        },
        "footnotes": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/footnote"
          },
          "description": "Unique book-wide definitions for source-scoped note runs."
        }
      }
    },
    "richVolume": {
      "description": "A 2.3 volume: each unit read whole, or refused.",
      "propertyNames": {
        "enum": [
          "meta",
          "book",
          "bookNumber",
          "abbreviations",
          "frontMatter",
          "chapters",
          "footnotes",
          "indices",
          "media",
          "extraction"
        ]
      },
      "properties": {
        "book": {
          "type": "string",
          "minLength": 1
        },
        "meta": {
          "additionalProperties": false,
          "properties": {
            "schemaVersion": {
              "not": {
                "pattern": "\u0000"
              }
            },
            "id": {
              "type": "string",
              "minLength": 1,
              "not": {
                "pattern": "\u0000"
              }
            },
            "type": {
              "const": "commentary"
            },
            "name": {
              "type": "string",
              "minLength": 1,
              "not": {
                "pattern": "\u0000"
              }
            },
            "description": {
              "not": {
                "pattern": "\u0000"
              }
            },
            "seriesAbbrev": {
              "type": "string",
              "minLength": 1,
              "not": {
                "pattern": "\u0000"
              }
            },
            "seriesFull": {
              "type": "string",
              "minLength": 1,
              "not": {
                "pattern": "\u0000"
              }
            },
            "title": {
              "type": "string",
              "minLength": 1,
              "not": {
                "pattern": "\u0000"
              }
            },
            "author": {
              "not": {
                "pattern": "\u0000"
              }
            },
            "editor": {
              "not": {
                "pattern": "\u0000"
              }
            },
            "publisher": {
              "not": {
                "pattern": "\u0000"
              }
            },
            "year": {}
          }
        },
        "abbreviations": {
          "type": "array",
          "items": {
            "allOf": [
              {
                "$ref": "#/definitions/abbreviation"
              },
              {
                "properties": {
                  "abbrev": {},
                  "expansion": {},
                  "category": {}
                },
                "additionalProperties": false
              }
            ]
          }
        },
        "extraction": {
          "type": "object",
          "properties": {
            "sourceTracked": {
              "type": "boolean",
              "description": "Built from source-ordered entries, in printed order."
            }
          },
          "additionalProperties": false
        },
        "bookNumber": {
          "type": "integer",
          "minimum": 1,
          "maximum": 66
        },
        "frontMatter": {
          "type": "object",
          "properties": {
            "sections": {
              "type": "array",
              "items": {
                "$ref": "#/definitions/frontMatterSection"
              }
            }
          },
          "additionalProperties": false
        },
        "footnotes": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/richNote"
          }
        },
        "media": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/mediaReference"
          }
        },
        "chapters": {
          "$ref": "#/definitions/noScopedNotes"
        }
      },
      "not": {
        "required": [
          "footnoteIds"
        ]
      },
      "if": {
        "required": [
          "extraction"
        ],
        "properties": {
          "extraction": {
            "required": [
              "sourceTracked"
            ],
            "properties": {
              "sourceTracked": {
                "const": true
              }
            }
          }
        }
      },
      "then": {
        "properties": {
          "chapters": {
            "type": "array",
            "items": {
              "$ref": "#/definitions/trackedChapter"
            }
          }
        }
      },
      "else": {
        "properties": {
          "chapters": {
            "type": "array",
            "items": {
              "$ref": "#/definitions/placedChapter"
            }
          }
        }
      }
    }
  }
}

"""##
}
