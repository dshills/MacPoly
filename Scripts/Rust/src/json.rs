//! The small part of JSON the connection needs, so that a script is one file
//! without other packages.

use crate::{Error, Result};

/// A value MacPoly returned.
#[derive(Clone, Debug, PartialEq)]
pub enum Json {
    Null,
    Bool(bool),
    Number(f64),
    Text(String),
    List(Vec<Json>),
    Record(Vec<(String, Json)>),
}

impl Json {
    pub fn get(&self, key: &str) -> Option<&Json> {
        match self {
            Json::Record(fields) => fields.iter().find(|(name, _)| name == key).map(|(_, value)| value),
            _ => None,
        }
    }
    pub fn text(&self) -> Option<&str> {
        if let Json::Text(text) = self { Some(text) } else { None }
    }
    pub fn number(&self) -> Option<f64> {
        if let Json::Number(number) = self { Some(*number) } else { None }
    }
    pub fn list(&self) -> Option<&[Json]> {
        if let Json::List(items) = self { Some(items) } else { None }
    }

    /// Reads JSON text, for the settings of tools that take lists of steps.
    pub fn parse(text: &str) -> Result<Json> {
        let mut reader = Reader { text, at: 0, depth: 0 };
        let value = reader.value().filter(|_| reader.peek().is_none());
        value.ok_or_else(|| Error::new("invalid_reply", "MacPoly sent a reply that could not be read."))
    }
}

struct Reader<'a> {
    text: &'a str,
    at: usize,
    depth: u32,
}

impl Reader<'_> {
    fn peek(&mut self) -> Option<u8> {
        while self.text.as_bytes().get(self.at)?.is_ascii_whitespace() {
            self.at += 1;
        }
        Some(self.text.as_bytes()[self.at])
    }
    fn take(&mut self, byte: u8) -> Option<()> {
        (self.peek()? == byte).then(|| self.at += 1)
    }
    fn word(&mut self, word: &str, value: Json) -> Option<Json> {
        self.text[self.at..].starts_with(word).then(|| {
            self.at += word.len();
            value
        })
    }
    fn value(&mut self) -> Option<Json> {
        match self.peek()? {
            b'"' => self.string().map(Json::Text),
            b't' => self.word("true", Json::Bool(true)),
            b'f' => self.word("false", Json::Bool(false)),
            b'n' => self.word("null", Json::Null),
            b'[' => {
                let mut items = Vec::new();
                self.group(b']', |reader| {
                    items.push(reader.value()?);
                    Some(())
                })?;
                Some(Json::List(items))
            }
            b'{' => {
                let mut fields = Vec::new();
                self.group(b'}', |reader| {
                    reader.peek()?;
                    let key = reader.string()?;
                    reader.take(b':')?;
                    fields.push((key, reader.value()?));
                    Some(())
                })?;
                Some(Json::Record(fields))
            }
            _ => {
                let rest = &self.text[self.at..];
                let end = rest.find(|c: char| !matches!(c, '0'..='9' | '+' | '-' | '.' | 'e' | 'E')).unwrap_or(rest.len());
                self.at += end;
                rest[..end].parse().ok().map(Json::Number)
            }
        }
    }
    fn group(&mut self, close: u8, mut item: impl FnMut(&mut Self) -> Option<()>) -> Option<()> {
        self.at += 1;
        self.depth += 1;
        if self.depth > 64 {
            return None;
        }
        let mut first = true;
        while self.peek()? != close {
            if !first {
                self.take(b',')?;
            }
            first = false;
            item(self)?;
        }
        self.at += 1;
        self.depth -= 1;
        Some(())
    }
    fn string(&mut self) -> Option<String> {
        self.take(b'"')?;
        let mut out = String::new();
        loop {
            let rest = &self.text[self.at..];
            let end = rest.find(['"', '\\'])?;
            out.push_str(&rest[..end]);
            self.at += end + 1;
            if rest.as_bytes()[end] == b'"' {
                return Some(out);
            }
            let escape = *self.text.as_bytes().get(self.at)?;
            self.at += 1;
            out.push(match escape {
                b'b' => '\u{8}',
                b'f' => '\u{c}',
                b'n' => '\n',
                b'r' => '\r',
                b't' => '\t',
                b'u' => {
                    let mut code = self.hex()?;
                    if (0xD800..0xDC00).contains(&code) && self.text[self.at..].starts_with("\\u") {
                        self.at += 2;
                        code = 0x10000 + ((code - 0xD800) << 10) + self.hex()?.checked_sub(0xDC00).filter(|low| *low < 0x400)?;
                    }
                    char::from_u32(code)?
                }
                other if other.is_ascii() => other as char,
                _ => return None,
            });
        }
    }
    fn hex(&mut self) -> Option<u32> {
        let digits = self.text.get(self.at..self.at + 4)?;
        self.at += 4;
        u32::from_str_radix(digits, 16).ok()
    }
}

/// Something that can be read from a result.
pub trait FromJson: Sized {
    fn from_json(json: &Json) -> Option<Self>;
}

pub(crate) fn needed<T: FromJson>(json: &Json, key: &str) -> Option<T> {
    T::from_json(json.get(key)?)
}

pub(crate) fn maybe<T: FromJson>(json: &Json, key: &str) -> Option<Option<T>> {
    match json.get(key) {
        None | Some(Json::Null) => Some(None),
        Some(value) => T::from_json(value).map(Some),
    }
}

impl FromJson for Json {
    fn from_json(json: &Json) -> Option<Self> {
        Some(json.clone())
    }
}
impl FromJson for String {
    fn from_json(json: &Json) -> Option<Self> {
        json.text().map(str::to_owned)
    }
}
impl FromJson for f64 {
    fn from_json(json: &Json) -> Option<Self> {
        json.number()
    }
}
impl FromJson for i64 {
    fn from_json(json: &Json) -> Option<Self> {
        json.number().map(|n| n as i64)
    }
}
impl FromJson for bool {
    fn from_json(json: &Json) -> Option<Self> {
        if let Json::Bool(value) = json { Some(*value) } else { None }
    }
}
impl<const N: usize> FromJson for [f64; N] {
    fn from_json(json: &Json) -> Option<Self> {
        json.list()?.iter().map(Json::number).collect::<Option<Vec<_>>>()?.try_into().ok()
    }
}
macro_rules! lists {
    ($($item:ty),*) => { $(impl FromJson for Vec<$item> {
        fn from_json(json: &Json) -> Option<Self> {
            json.list()?.iter().map(<$item>::from_json).collect()
        }
    })* };
}
lists!(String, Json);
macro_rules! buffers {
    ($($item:ty),*) => { $(
        impl FromJson for Vec<$item> {
            fn from_json(json: &Json) -> Option<Self> {
                let raw = unpack(json.text()?)?;
                let (items, rest) = raw.as_chunks();
                rest.is_empty().then(|| items.iter().map(|bytes| <$item>::from_le_bytes(*bytes)).collect())
            }
        }
        impl Write for &[$item] {
            fn write(&self, out: &mut Writer) {
                out.base64(&self.iter().flat_map(|value| value.to_le_bytes()).collect::<Vec<_>>());
            }
        }
    )* };
}
buffers!(f32, u32);

impl FromJson for Vec<f64> {
    fn from_json(json: &Json) -> Option<Self> {
        let raw = unpack(json.text()?)?;
        let (items, rest) = raw.as_chunks();
        rest.is_empty().then(|| items.iter().map(|bytes| f64::from_le_bytes(*bytes)).collect())
    }
}

const DIGITS: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

pub(crate) fn unpack(text: &str) -> Option<Vec<u8>> {
    let mut values = [255u8; 256];
    for (i, digit) in DIGITS.iter().enumerate() {
        values[*digit as usize] = i as u8;
    }
    let (mut raw, mut bits, mut count) = (Vec::with_capacity(text.len() * 3 / 4), 0u32, 0);
    for byte in text.trim_end_matches('=').bytes() {
        let value = values[byte as usize];
        if value == 255 {
            return None;
        }
        bits = bits << 6 | value as u32;
        count += 6;
        if count >= 8 {
            count -= 8;
            raw.push((bits >> count) as u8);
        }
    }
    Some(raw)
}

/// Collects the fields of a command.
#[derive(Default)]
pub struct Writer {
    pub(crate) text: String,
    has_fields: bool,
    pub(crate) endless: bool,
}

impl Writer {
    pub fn field(&mut self, key: &str, value: &dyn Write) {
        if self.has_fields {
            self.text.push(',');
        }
        self.has_fields = true;
        key.write(self);
        self.text.push(':');
        value.write(self);
    }
    pub fn optional<T: Write>(&mut self, key: &str, value: &Option<T>) {
        if let Some(value) = value {
            self.field(key, value);
        }
    }
    pub(crate) fn record(&mut self, op: Option<&str>, fields: &dyn Fields) {
        let outside = std::mem::replace(&mut self.has_fields, false);
        self.text.push('{');
        if let Some(op) = op {
            self.field("op", &op);
        }
        fields.write(self);
        self.text.push('}');
        self.has_fields = outside;
    }
    fn items<T: Write>(&mut self, items: &[T]) {
        self.text.push('[');
        for (i, item) in items.iter().enumerate() {
            if i > 0 {
                self.text.push(',');
            }
            item.write(self);
        }
        self.text.push(']');
    }
    fn base64(&mut self, raw: &[u8]) {
        self.text.push('"');
        for three in raw.chunks(3) {
            let bits = three.iter().fold(0u32, |bits, byte| bits << 8 | *byte as u32) << (8 * (3 - three.len()));
            for i in 0..4 {
                self.text.push(if i <= three.len() { DIGITS[(bits >> (18 - 6 * i) & 63) as usize] as char } else { '=' });
            }
        }
        self.text.push('"');
    }
}

/// Named values: the fields of a command or the settings of an operation.
pub trait Fields {
    fn write(&self, out: &mut Writer);
}

/// Something that can be the value of a field.
pub trait Write {
    fn write(&self, out: &mut Writer);
}

impl Write for str {
    fn write(&self, out: &mut Writer) {
        out.text.push('"');
        for c in self.chars() {
            match c {
                '"' | '\\' => out.text.extend(['\\', c]),
                c if (c as u32) < 32 => out.text.push_str(&format!("\\u{:04x}", c as u32)),
                c => out.text.push(c),
            }
        }
        out.text.push('"');
    }
}
impl Write for &str {
    fn write(&self, out: &mut Writer) {
        (**self).write(out);
    }
}
impl Write for f64 {
    fn write(&self, out: &mut Writer) {
        out.endless |= !self.is_finite();
        out.text.push_str(&self.to_string());
    }
}
macro_rules! plain {
    ($($kind:ty),*) => { $(impl Write for $kind {
        fn write(&self, out: &mut Writer) {
            out.text.push_str(&self.to_string());
        }
    })* };
}
plain!(i64, usize, bool);
impl<const N: usize> Write for [f64; N] {
    fn write(&self, out: &mut Writer) {
        out.items(self);
    }
}
impl Write for &[usize] {
    fn write(&self, out: &mut Writer) {
        out.items(self);
    }
}
impl Write for &[&str] {
    fn write(&self, out: &mut Writer) {
        out.items(self);
    }
}
impl Write for &[[f64; 3]] {
    fn write(&self, out: &mut Writer) {
        out.items(self);
    }
}
impl Write for &Json {
    fn write(&self, out: &mut Writer) {
        match self {
            Json::Null => out.text.push_str("null"),
            Json::Bool(value) => value.write(out),
            Json::Number(value) => value.write(out),
            Json::Text(value) => value.as_str().write(out),
            Json::List(items) => out.items(&items.iter().collect::<Vec<_>>()),
            Json::Record(fields) => {
                out.text.push('{');
                for (i, (key, value)) in fields.iter().enumerate() {
                    out.text.push_str(if i > 0 { "," } else { "" });
                    key.as_str().write(out);
                    out.text.push(':');
                    value.write(out);
                }
                out.text.push('}');
            }
        }
    }
}
impl Write for &[Json] {
    fn write(&self, out: &mut Writer) {
        out.items(&self.iter().collect::<Vec<_>>());
    }
}
impl Write for &dyn Fields {
    fn write(&self, out: &mut Writer) {
        out.record(None, *self);
    }
}
/// A flat list of numbers. A mesh buffer is a `Buffer`.
impl Write for &[f64] {
    fn write(&self, out: &mut Writer) {
        out.items(self);
    }
}
/// Numbers that travel as base64.
#[derive(Clone, Copy, Default)]
pub struct Buffer<'a>(pub &'a [f64]);
impl Write for Buffer<'_> {
    fn write(&self, out: &mut Writer) {
        out.base64(&self.0.iter().flat_map(|value| value.to_le_bytes()).collect::<Vec<_>>());
    }
}
