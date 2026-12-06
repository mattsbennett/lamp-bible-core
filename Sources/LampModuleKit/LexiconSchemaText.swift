// Generated from Schemas/lexicon_schema.json; held equal to it by
// LexiconSchemaTests. Edit the schema, not this.

enum LexiconSchemaText {
    static let json = ##"""
{
  "$schema": "http://json-schema.org/draft-07/schema#",
  "$id": "lexicon-schema-v3.0",
  "title": "Bible Lexicon Schema",
  "description": "Schema for Bible dictionaries and lexicons. Version 3.0 nests senses as the source prints its outline, each sense holding its own level's text, every object closed; it is read whole or refused, and any other version 3 or above is refused. Version 2.1 and earlier are read as they always were. Commentaries have their own schema (commentary_schema.json).",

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
      "description": "A 3.0 lexicon's metadata: as 2.1's, with its key type and language required.",
      "properties": {
        "schemaVersion": { "const": "3.0" },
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
    }
  },

  "type": "object",
  "required": ["meta", "entries"],
  "if": {
    "required": ["meta"],
    "properties": { "meta": { "required": ["schemaVersion"], "properties": { "schemaVersion": { "const": "3.0" } } } }
  },
  "then": { "$ref": "#/definitions/lexicon3" },
  "else": { "$ref": "#/definitions/legacyLexicon" }
}

"""##
}
