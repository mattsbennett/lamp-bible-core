// Generated from Schemas/lexicon_schema.json; held equal to it by
// LexiconSchemaTests. Edit the schema, not this.

enum LexiconSchemaText {
    static let json = ##"""
{
  "$schema": "http://json-schema.org/draft-07/schema#",
  "$id": "lexicon-schema-v3.1",
  "title": "Bible Lexicon Schema",
  "description": "Schema for Bible dictionaries and lexicons. Version 3.0 nests senses as the source prints its outline, each sense holding its own level's text, every object closed; 3.1 adds articles, a headword's body as the book's blocks. Each is read whole or refused, and any other version 3 or above is refused. Version 2.1 and earlier are read as they always were. Commentaries have their own schema (commentary_schema.json).",

  "definitions": {
    "annotation": {
      "type": "object",
      "description": "Inline annotation within text",
      "properties": {
        "type": {
          "type": "string",
          "enum": ["footnote", "scripture", "strongs", "greek", "hebrew", "crossref", "abbrev", "page", "lexicon-ref", "emphasis"]
        },
        "start": { "type": "integer", "description": "Code-point (Unicode scalar) offset start position" },
        "end": { "type": "integer", "description": "Code-point (Unicode scalar) offset end position" },
        "id": { "type": "string", "description": "Reference ID (e.g. a Strong's key)" },
        "text": { "type": "string", "description": "The annotated text itself" },
        "implicit": { "type": "boolean", "description": "True if this was an implicit reference (e.g., 'v. 5' or '7:21, 28') rather than explicit (e.g., 'Rom 10:5')" },
        "data": {
          "type": "object",
          "description": "Additional data depending on annotation type",
          "properties": {
            "sv": { "type": "integer", "description": "Start verse ref (BBCCCVVV) for scripture annotations" },
            "style": { "type": "string", "enum": ["bold", "italic", "underline"], "description": "Emphasis style; no style is italic" },
            "ev": { "type": "integer", "description": "End verse ref (BBCCCVVV) for scripture ranges" },
            "refs": {
              "type": "array",
              "description": "Array of discrete verse references for comma-separated lists like '7:21, 28'",
              "items": {
                "type": "object",
                "properties": {
                  "sv": { "type": "integer", "description": "Start verse ref (BBCCCVVV)" },
                  "ev": { "type": "integer", "description": "End verse ref (BBCCCVVV) for ranges within the list" }
                },
                "required": ["sv"]
              }
            },
            "strongs": { "type": "string", "description": "Strong's number (e.g., G1080, H1234)" },
            "lexiconId": { "type": "string", "description": "Cross-reference to another lexicon entry (e.g., BDB123)" },
            "transliteration": { "type": "string" },
            "expansion": { "type": "string", "description": "Expanded form of abbreviation" },
            "pageNum": { "type": "string" }
          }
        }
      },
      "required": ["type", "start", "end"]
    },

    "annotatedText": {
      "type": "object",
      "description": "Text content with annotations",
      "properties": {
        "text": { "type": "string", "description": "Plain text content (markers stripped for searchability)" },
        "annotations": {
          "type": "array",
          "items": { "$ref": "#/definitions/annotation" }
        }
      },
      "required": ["text"]
    },

    "verseRef": {
      "type": "integer",
      "description": "Numeric verse reference in BBCCCVVV format (book 2 digits, chapter 3 digits, verse 3 digits). E.g., 40001001 = Matt 1:1, 01001001 = Gen 1:1"
    },

    "sense": {
      "type": "object",
      "description": "A distinct meaning or usage of a dictionary entry",
      "properties": {
        "id": { "type": "integer", "description": "Sense number within this entry" },
        "partOfSpeech": { "type": "string", "description": "Grammatical category (noun, verb, etc.)" },
        "shortDefinition": {
          "oneOf": [
            { "type": "string" },
            { "$ref": "#/definitions/annotatedText" }
          ],
          "description": "Brief gloss or summary definition"
        },
        "definition": {
          "oneOf": [
            { "type": "string" },
            { "$ref": "#/definitions/annotatedText" }
          ],
          "description": "Full definition with usage examples"
        },
        "derivation": {
          "oneOf": [
            { "type": "string" },
            { "$ref": "#/definitions/annotatedText" }
          ],
          "description": "Etymology or word derivation"
        },
        "usage": { "type": "string", "description": "Usage notes" },
        "gloss": { "type": "string", "description": "Simple one-word gloss" },
        "references": {
          "type": "array",
          "description": "Bible verses where this sense occurs",
          "items": {
            "type": "object",
            "properties": {
              "sv": { "$ref": "#/definitions/verseRef" },
              "ev": { "$ref": "#/definitions/verseRef" }
            },
            "required": ["sv"]
          }
        },
        "subMeanings": {
          "type": "array",
          "description": "The lettered Strong's numbers this sense stands for (e.g., G2424I), as a translation word's subKey names them, so a word opens its own sense",
          "items": { "type": "string" }
        },
        "septuagintHebrew": {
          "type": "array",
          "description": "Hebrew words the Septuagint renders with this Greek word, as the lexicon says; strongs only where exactly one Hebrew word fits",
          "items": {
            "type": "object",
            "properties": {
              "text": { "type": "string", "description": "The Hebrew word as the lexicon prints it" },
              "stem": { "type": "string", "description": "The verb stem the lexicon names, e.g. pi." },
              "strongs": { "type": "string", "description": "Strong's Hebrew number, e.g. H2896" }
            },
            "required": ["text"]
          }
        },
        "louwNida": { "type": "string", "description": "The Louw-Nida number of this meaning, e.g. 8.63" },
        "domain": { "type": "string", "description": "The Louw-Nida semantic domain this meaning is filed under, e.g. Body, Body Parts, and Body Products" },
        "subdomain": { "type": "string", "description": "The subdomain within it, e.g. Parts of the Body" },
        "translationUsages": {
          "type": "array",
          "description": "Word translation usage counts from Bible versions",
          "items": {
            "type": "object",
            "properties": {
              "version": { "type": "string", "description": "Bible version abbreviation (KJV, ESV, etc.)" },
              "translations": {
                "type": "array",
                "items": {
                  "type": "object",
                  "properties": {
                    "word": { "type": "string", "description": "English translation word" },
                    "count": { "type": "integer", "description": "Number of occurrences" }
                  },
                  "required": ["word"]
                }
              }
            },
            "required": ["version", "translations"]
          }
        }
      },
      "required": ["id"]
    },

    "dictionaryEntry": {
      "type": "object",
      "description": "A single dictionary/lexicon entry",
      "properties": {
        "key": { "type": "string", "description": "Entry key (e.g., H1234, G5678, BDB123)" },
        "lemma": { "type": "string", "description": "Hebrew/Greek word form" },
        "transliteration": { "type": "string", "description": "Romanized form" },
        "pronunciation": { "type": "string", "description": "Pronunciation guide" },
        "senses": {
          "type": "array",
          "items": { "$ref": "#/definitions/sense" },
          "description": "Different meanings/usages of the word"
        }
      },
      "required": ["key", "senses"]
    },

    "legacyLexicon": {
      "description": "A lexicon of version 2.1 or earlier, read as it always was.",
      "type": "object",
      "properties": {
        "meta": {
          "type": "object",
          "description": "Module metadata",
          "properties": {
            "schemaVersion": { "type": "string", "description": "Schema version" },
            "id": { "type": "string", "description": "Unique module identifier (e.g., wsd_hebrew)" },
            "type": { "type": "string", "const": "dictionary", "description": "Module type" },
            "name": { "type": "string", "description": "Full module name" },
            "description": { "type": "string", "description": "Module description" },
            "seriesAbbrev": { "type": "string", "description": "Short series identifier (e.g., NIC, CWSD)" },
            "seriesFull": { "type": "string", "description": "Full series name" },
            "author": { "type": "string" },
            "editor": { "type": "string" },
            "publisher": { "type": "string" },
            "year": { "type": "integer" },
            "isbn": { "type": "string" },
            "keyType": { "type": "string", "description": "For dictionaries: strongs-hebrew, strongs-greek, bdb, etc." },
            "language": { "type": "string", "description": "Primary language: hebrew, greek, english" }
          },
          "required": ["schemaVersion", "id", "type", "name"]
        },

        "entries": {
          "type": "array",
          "items": { "$ref": "#/definitions/dictionaryEntry" },
          "description": "Dictionary entries"
        }
      },
      "required": ["meta", "entries"]
    },

    "lexicon3": {
      "type": "object",
      "description": "A 3.0 lexicon, every object closed.",
      "properties": {
        "meta": { "$ref": "#/definitions/meta3" },
        "entries": {
          "type": "array",
          "items": { "$ref": "#/definitions/entry3" },
          "description": "Dictionary entries"
        }
      },
      "required": ["meta", "entries"],
      "additionalProperties": false
    },

    "meta3": {
      "type": "object",
      "description": "A 3.0 or 3.1 lexicon's metadata: as 2.1's, with its key type and language required.",
      "properties": {
        "schemaVersion": { "enum": ["3.0", "3.1"] },
        "id": { "type": "string", "minLength": 1, "description": "Unique module identifier (e.g., bdb)" },
        "type": { "const": "dictionary" },
        "name": { "type": "string", "minLength": 1, "description": "Full module name" },
        "description": { "type": "string" },
        "seriesAbbrev": { "type": "string" },
        "seriesFull": { "type": "string" },
        "author": { "type": "string" },
        "editor": { "type": "string" },
        "publisher": { "type": "string" },
        "year": { "type": "integer" },
        "isbn": { "type": "string" },
        "keyType": { "type": "string", "minLength": 1, "description": "What the keys are: strongs, bdb, headword (a Bible dictionary's articles, which a Strong's key never opens), etc." },
        "language": { "type": "string", "minLength": 1, "description": "Primary language: hebrew, greek, english" }
      },
      "required": ["schemaVersion", "id", "type", "name", "keyType", "language"],
      "additionalProperties": false
    },

    "entry3": {
      "type": "object",
      "description": "A 3.0 entry. Its key is printable ASCII without spaces, matched without case.",
      "properties": {
        "key": { "type": "string", "minLength": 1, "not": { "pattern": "[^!-~]" }, "description": "Entry key (e.g., H1234, BDB123, Abraham): printable ASCII, no spaces. Said as no character outside it, since a pattern's $ may match before a final newline." },
        "lemma": { "type": "string" },
        "transliteration": { "type": "string" },
        "pronunciation": { "type": "string" },
        "senses": {
          "type": "array",
          "items": { "$ref": "#/definitions/sense3" },
          "description": "The entry's top-level senses, in print order: what a summary and a popover read"
        }
      },
      "required": ["key", "senses"],
      "additionalProperties": false
    },

    "sense3": {
      "type": "object",
      "description": "A 3.0 sense: its own level's text, and the senses printed under it. It holds text or senses, or both. Its id is unique in the entry across the tree, and the tree is at most eight levels deep.",
      "properties": {
        "id": { "type": "string", "minLength": 1, "description": "Unique in the entry, at every level (e.g., 1, 1.a)" },
        "label": { "type": "string", "minLength": 1, "description": "The mark the source prints for this sense (1., a., Qal), not repeated in its text" },
        "partOfSpeech": { "type": "string" },
        "gloss": { "type": "string" },
        "shortDefinition": { "$ref": "#/definitions/text3" },
        "definition": { "$ref": "#/definitions/text3" },
        "derivation": { "$ref": "#/definitions/text3" },
        "usage": { "type": "string" },
        "references": {
          "type": "array",
          "description": "Bible verses where this sense occurs",
          "items": {
            "type": "object",
            "properties": {
              "sv": { "$ref": "#/definitions/verseRef" },
              "ev": { "$ref": "#/definitions/verseRef" }
            },
            "required": ["sv"],
            "additionalProperties": false
          }
        },
        "subMeanings": {
          "type": "array",
          "description": "The lettered Strong's numbers this sense stands for (e.g., G2424I), as a translation word's subKey names them, so a word opens its own sense",
          "items": { "type": "string" }
        },
        "septuagintHebrew": {
          "type": "array",
          "items": {
            "type": "object",
            "properties": {
              "text": { "type": "string" },
              "stem": { "type": "string" },
              "strongs": { "type": "string" }
            },
            "required": ["text"],
            "additionalProperties": false
          }
        },
        "translationUsages": {
          "type": "array",
          "items": {
            "type": "object",
            "properties": {
              "version": { "type": "string" },
              "translations": {
                "type": "array",
                "items": {
                  "type": "object",
                  "properties": {
                    "word": { "type": "string" },
                    "count": { "type": "integer" }
                  },
                  "required": ["word"],
                  "additionalProperties": false
                }
              }
            },
            "required": ["version", "translations"],
            "additionalProperties": false
          }
        },
        "senses": {
          "type": "array",
          "minItems": 1,
          "items": { "$ref": "#/definitions/sense3" },
          "description": "The senses printed under this one, in print order"
        }
      },
      "required": ["id"],
      "anyOf": [
        { "required": ["definition"] },
        { "required": ["shortDefinition"] },
        { "required": ["gloss"] },
        { "required": ["senses"] }
      ],
      "additionalProperties": false
    },

    "text3": {
      "oneOf": [
        { "type": "string" },
        { "$ref": "#/definitions/annotatedText3" }
      ]
    },

    "annotatedText3": {
      "type": "object",
      "properties": {
        "text": { "type": "string" },
        "annotations": {
          "type": "array",
          "items": { "$ref": "#/definitions/annotation3" }
        }
      },
      "required": ["text"],
      "additionalProperties": false
    },

    "annotation3": {
      "type": "object",
      "description": "A 3.0 annotation: its offsets count code points (Unicode scalars) in its text's `text`, and its own `text` is that slice.",
      "properties": {
        "type": { "$ref": "#/definitions/annotation/properties/type" },
        "start": { "type": "integer", "minimum": 0 },
        "end": { "type": "integer", "minimum": 0 },
        "text": { "type": "string" },
        "data": { "$ref": "#/definitions/annotationData3" }
      },
      "required": ["type", "start", "end", "text"],
      "additionalProperties": false
    },

    "annotationData3": {
      "type": "object",
      "description": "What a 3.0 annotation points at, closed: a passage (sv, ev, refs), an emphasis's style, a Strong's number, another entry of this lexicon (lexiconId, its key), or an abbreviation's expansion.",
      "properties": {
        "sv": { "$ref": "#/definitions/verseRef" },
        "ev": { "$ref": "#/definitions/verseRef" },
        "refs": {
          "type": "array",
          "items": {
            "type": "object",
            "properties": {
              "sv": { "$ref": "#/definitions/verseRef" },
              "ev": { "$ref": "#/definitions/verseRef" }
            },
            "required": ["sv"],
            "additionalProperties": false
          }
        },
        "style": { "type": "string", "enum": ["bold", "italic"], "description": "An emphasis's style, none being italic; underline, which no lexicon reader draws, is 2.1's alone" },
        "strongs": { "type": "string" },
        "lexiconId": { "type": "string", "description": "The key of another entry in this lexicon, which the link opens" },
        "transliteration": { "type": "string" },
        "expansion": { "type": "string" },
        "pageNum": { "type": "string" }
      },
      "additionalProperties": false
    },

    "lexicon31": {
      "type": "object",
      "description": "A 3.1 lexicon, every object closed: 3.0's, whose entries may also hold an article.",
      "properties": {
        "meta": {
          "$ref": "#/definitions/meta3"
        },
        "media": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/articleMediaReference"
          }
        },
        "entries": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/entry31"
          },
          "description": "Dictionary entries, in print order"
        }
      },
      "required": [
        "meta",
        "entries"
      ],
      "additionalProperties": false
    },
    "articleMediaReference": {
      "type": "object",
      "description": "Reference to an image or audio file packaged with the module.",
      "properties": {
        "id": {
          "type": "string",
          "minLength": 1,
          "description": "Unique media identifier"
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
          "minLength": 1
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
    "entry31": {
      "type": "object",
      "description": "A 3.1 entry: 3.0's, with its senses, an article, or both. An article is a headword's body as blocks, the book's (closed), each block id unique in the entry; it has a headword (lemma), and may name the printed division it is listed under.",
      "properties": {
        "key": {
          "$ref": "#/definitions/entry3/properties/key"
        },
        "lemma": {
          "type": "string"
        },
        "transliteration": {
          "type": "string"
        },
        "pronunciation": {
          "type": "string"
        },
        "senses": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/sense3"
          },
          "description": "The entry's top-level senses, in print order: what a summary and a popover read"
        },
        "blocks": {
          "type": "array",
          "minItems": 1,
          "items": {
            "$ref": "#/definitions/articleBlock"
          },
          "description": "The entry's article, as blocks in print order"
        },
        "division": {
          "type": "string",
          "minLength": 1,
          "description": "The printed division an article is listed under, as a letter's page (A, B)"
        }
      },
      "required": [
        "key"
      ],
      "anyOf": [
        {
          "required": [
            "senses"
          ]
        },
        {
          "required": [
            "blocks"
          ]
        }
      ],
      "dependencies": {
        "division": [
          "blocks"
        ]
      },
      "if": {
        "required": [
          "blocks"
        ]
      },
      "then": {
        "required": [
          "lemma"
        ],
        "properties": {
          "lemma": {
            "minLength": 1
          }
        }
      },
      "additionalProperties": false
    },
    "articleBlock": {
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
          "$ref": "#/definitions/articleText"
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
            "$ref": "#/definitions/articleListItem"
          }
        },
        "columnCount": {
          "type": "integer",
          "minimum": 1
        },
        "rows": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/articleTableRow"
          }
        },
        "mediaId": {
          "type": "string",
          "description": "ID of an item in the top-level media array"
        },
        "caption": {
          "$ref": "#/definitions/articleTextValue"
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
          "$ref": "#/definitions/articleTextValue",
          "description": "A figure's title."
        },
        "subtitle": {
          "$ref": "#/definitions/articleTextValue",
          "description": "A figure's second line, such as an era or date."
        },
        "children": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/articleFigureChild"
          },
          "description": "A figure's contents, in printed order. A later titled part opens with a heading child."
        },
        "notes": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/articleText"
          },
          "description": "Notes printed under a figure."
        },
        "legend": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/articleLegendEntry"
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
        }
      ],
      "additionalProperties": false
    },
    "articleFigureChild": {
      "description": "A block inside a figure: a picture, paragraph, list, table or heading. Never another figure.",
      "allOf": [
        {
          "$ref": "#/definitions/articleBlock"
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
    "articleText": {
      "type": "object",
      "description": "Plain text plus offset-based annotations and footnote markers.",
      "properties": {
        "text": {
          "type": "string"
        },
        "annotations": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/articleAnnotation"
          }
        },
        "footnote_refs": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/articleFootnoteReference"
          }
        }
      },
      "required": [
        "text"
      ],
      "additionalProperties": false
    },
    "articleTextValue": {
      "oneOf": [
        {
          "type": "string"
        },
        {
          "$ref": "#/definitions/articleText"
        }
      ]
    },
    "articleAnnotation": {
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
            "superscript"
          ],
          "description": "smallcaps covers the capitals as written, \"ORD\" in \"LORD\"; superscript the characters printed raised, as a source's sup. A reader that does not know either draws the words plainly."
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
              "$ref": "#/definitions/articleVerseRef"
            },
            "ev": {
              "$ref": "#/definitions/articleVerseRef"
            },
            "refs": {
              "type": "array",
              "items": {
                "$ref": "#/definitions/articleVerseRange"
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
        }
      ],
      "additionalProperties": false
    },
    "articleFootnoteReference": {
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
    "articleListItem": {
      "type": "object",
      "properties": {
        "content": {
          "$ref": "#/definitions/articleText"
        },
        "label": {
          "type": "string",
          "minLength": 1,
          "description": "The mark the source prints for this item (\"1.2.\", \"(a)\"), not repeated in its content. A reader that does not know it numbers or bullets the list itself."
        },
        "children": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/articleListItem"
          }
        }
      },
      "required": [
        "content"
      ],
      "additionalProperties": false
    },
    "articleTableRow": {
      "type": "object",
      "properties": {
        "cells": {
          "type": "array",
          "items": {
            "$ref": "#/definitions/articleTableCell"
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
    "articleTableCell": {
      "type": "object",
      "description": "One cell in a table, positioned by its zero-based column index.",
      "properties": {
        "content": {
          "$ref": "#/definitions/articleText"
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
    "articleLegendEntry": {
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
    "articleVerseRef": {
      "type": "integer",
      "minimum": 1001001,
      "description": "Numeric verse reference in BBCCCVVV format (for example, 40001001 for Matthew 1:1)."
    },
    "articleVerseRange": {
      "type": "object",
      "properties": {
        "sv": {
          "$ref": "#/definitions/articleVerseRef",
          "description": "Start verse reference"
        },
        "ev": {
          "$ref": "#/definitions/articleVerseRef",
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
    "linkTarget": {
      "type": "object",
      "description": "A place in an installed module, by kind and declared ID. In a lexicon, an omitted kind is this lexicon: an entry (entry), here or in another lexicon; a commentary's passage or front matter and a book's section are another module's, named with its kind.",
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
          "description": "A block id inside the unit, section or entry the rest of the target finds."
        },
        "entry": {
          "type": "string",
          "minLength": 1,
          "description": "A dictionary entry's key, in this lexicon or, with kind and module, another."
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
            "sv",
            "kind",
            "module"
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
          "description": "A commentary passage: in a book, always another module's, so named with its kind."
        },
        {
          "required": [
            "book",
            "section",
            "kind",
            "module"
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
          "description": "A commentary volume's front matter: in a book, always another module's."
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
            "entry"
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
          "description": "A dictionary entry, by its key: in this lexicon or, with kind and module, another."
        }
      ],
      "additionalProperties": false
    }
  },

  "type": "object",
  "required": ["meta", "entries"],
  "if": {
    "required": ["meta"],
    "properties": { "meta": { "required": ["schemaVersion"], "properties": { "schemaVersion": { "const": "3.0" } } } }
  },
  "then": { "$ref": "#/definitions/lexicon3" },
  "else": {
    "if": {
      "required": ["meta"],
      "properties": { "meta": { "required": ["schemaVersion"], "properties": { "schemaVersion": { "const": "3.1" } } } }
    },
    "then": { "$ref": "#/definitions/lexicon31" },
    "else": { "$ref": "#/definitions/legacyLexicon" }
  }
}

"""##
}
