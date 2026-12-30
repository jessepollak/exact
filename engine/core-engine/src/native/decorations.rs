use super::{insert, PropId, Properties, Sides, StringProperty};
use crate::carried::owned_text;
use exact_core_plan::ColumnLink;
use exact_scene::{FieldDecorations, FieldSpan};
use exact_schema::decorations::{Decorations, Range, Span};

pub(crate) fn publish(
    sides: &mut Sides,
    node: u32,
    props: &Properties,
    columns: Option<&ColumnLink>,
) -> Result<(), String> {
    let Some(columns) = columns else {
        return Ok(());
    };
    let Some(record) = owned_text(props, PropId::Decorations) else {
        return Ok(());
    };
    let table = owned_text(props, PropId::DecorationStyles).ok_or("missing decoration styles")?;
    let (value, spans): (String, Vec<(String, u32, u32)>) =
        serde_json::from_str(&record).map_err(|e| format!("invalid decorations: {e}"))?;
    let spans = spans
        .into_iter()
        .map(|(name, start, end)| Span {
            name,
            range: Range { start, end },
        })
        .collect();
    let record = Decorations { value, spans };
    let current = match props.string(StringProperty::Value) {
        Some(source) => source.with_str(|text| text == record.value),
        None => record.value.is_empty(),
    };
    let mut wire = Vec::new();
    // Ranges computed for other text can name different characters in this one.
    let spans = if current {
        record.resolve(&record.value).spans
    } else {
        Vec::new()
    };
    for span in spans {
        let Some([flags, light, dark, background, night, radius]) =
            (columns.decoration)(&table, &span.name)
        else {
            continue;
        };
        let mut bytes = [0; FieldSpan::LAYOUT_SIZE];
        for (offset, word) in [
            (FieldSpan::OFFSET_START, span.range.start),
            (FieldSpan::OFFSET_END, span.range.end),
            (FieldSpan::OFFSET_FLAGS, flags),
            (FieldSpan::OFFSET_LIGHT, light),
            (FieldSpan::OFFSET_DARK, dark),
            (FieldSpan::OFFSET_BACKGROUND_LIGHT, background),
            (FieldSpan::OFFSET_BACKGROUND_DARK, night),
            (FieldSpan::OFFSET_RADIUS, radius),
        ] {
            bytes[offset..offset + 4].copy_from_slice(&word.to_le_bytes());
        }
        wire.extend(bytes);
    }
    let mut text = exact_scene::exgl::encode_base64(&wire);
    if !text.is_empty() {
        text.push('\n');
        text.push_str(&record.value);
    }
    insert(sides, FieldDecorations::new(node), text);
    Ok(())
}
