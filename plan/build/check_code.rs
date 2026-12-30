//! Generates `Plan::check_code` for bytecode framing and index-operand validation.

use super::{parse_codec, Codec, Opcode};
use std::{collections::BTreeMap, fmt::Write as _};

pub(super) fn write_check_code(
    w: &mut String,
    all_enums: &[(String, Vec<String>)],
    opcodes: &[Opcode],
) {
    w.push_str(
        r#"
    /// Validate one body, including its operands and final return.
    pub fn check_code(&self, c: Code) -> Result<(), CodeError> {
        self.check_code_in(&mut self.code.reader(), c)
    }
    pub(crate) fn check_code_in(&self, code: &mut crate::code_pool::CodeReader<'_>, c: Code) -> Result<(), CodeError> {
        self.check_code_admitted_in::<{ table_id::ALL_MASK }>(code, c, &mut Default::default())
    }
    fn check_code_admitted_in<const ADMITTED: u128>(&self, code: &mut crate::code_pool::CodeReader<'_>, c: Code, scratch: &mut JumpChecks) -> Result<(), CodeError> {
        // Only page support affects operands. Specializing on the full table
        // mask would duplicate this loop in the loader and the engine.
        if ADMITTED & table_id::PAGINATED_MASK == 0 {
            self.check_instructions_in::<false>(code, c, scratch)
        } else {
            self.check_instructions_in::<true>(code, c, scratch)
        }
    }
    fn check_instructions_in<const PAGES: bool>(&self, code: &mut crate::code_pool::CodeReader<'_>, c: Code, scratch: &mut JumpChecks) -> Result<(), CodeError> {
        let bytes = code.get(c).ok_or(CodeError::Truncated { pc: 0 })?;
        let bytes = bytes.as_slice();
        if bytes.is_empty() { return Err(CodeError::Empty); }
        match *bytes {
            [op, ret]
                if ret == Opcode::Return as u8
                    && (op == Opcode::Unit as u8 || op == Opcode::None as u8) =>
            {
                return Ok(());
            }
            [op, _, ret] if ret == Opcode::Return as u8 && op == Opcode::Bool as u8 => {
                return Ok(());
            }
            [op, _, _, ret]
                if ret == Opcode::Return as u8
                    && (op == Opcode::LoadParam as u8
                        || op == Opcode::LoadItem as u8
                        || op == Opcode::LoadLocal as u8
                        || op == Opcode::LoadIndex as u8) =>
            {
                return Ok(());
            }
            [op, a, b, c0, d, ret] if ret == Opcode::Return as u8 => {
                if op == Opcode::Str as u8 {
                    let v = u32::from_le_bytes([a, b, c0, d]);
                    return if (v as usize) < self.strings.len() {
                        Ok(())
                    } else {
                        Err(CodeError::BadIndex { pc: 0, table: "strings", index: v })
                    };
                }
                if op == Opcode::LoadSlot as u8 {
                    let v = u32::from_le_bytes([a, b, c0, d]);
                    return if (v as usize) < self.slots.len() {
                        Ok(())
                    } else {
                        Err(CodeError::BadIndex { pc: 0, table: "slots", index: v })
                    };
                }
                if op == Opcode::LoadDerive as u8 {
                    let v = u32::from_le_bytes([a, b, c0, d]);
                    return if (v as usize) < self.derives.len() {
                        Ok(())
                    } else {
                        Err(CodeError::BadIndex { pc: 0, table: "derives", index: v })
                    };
                }
            }
            [op, b0, b1, b2, b3, b4, b5, b6, b7, ret]
                if ret == Opcode::Return as u8 && op == Opcode::Number as u8 =>
            {
                return if f64::from_le_bytes([b0, b1, b2, b3, b4, b5, b6, b7]).is_finite() {
                    Ok(())
                } else {
                    Err(CodeError::NonFinite { pc: 0 })
                };
            }
            _ => {}
        }
        let mut r = Reader::new(bytes);
        let mut last = None;
        let JumpChecks { boundaries, jumps, bodies, .. } = scratch;
        jumps.clear();
        bodies.clear();
        boundaries.clear();
        while !r.is_empty() {
            let pc = r.position();
            let cut = |_| CodeError::Truncated { pc };
            let b = r.u8().map_err(cut)?;
            let op = Opcode::from_wire(b).ok_or(CodeError::UnknownOpcode { pc, byte: b })?;
            match op {
"#,
    );
    write_operand_arms(w, all_enums, opcodes);
    w.push_str(
        r#"            }
            // A forward jump can only target instruction ends from here on.
            if !jumps.is_empty() {
                if boundaries.is_empty() { boundaries.resize(bytes.len() / 64 + 1, 0); }
                let end = r.position();
                boundaries[end / 64] |= 1 << (end % 64);
            }
            last = Some(op);
        }
        if last != Some(Opcode::Return) { return Err(CodeError::NoReturn); }
"#,
    );
    let _ = writeln!(w, "        for &(pc, target) in jumps.iter() {{ let t = target as usize; if t <= pc || t > bytes.len() || boundaries[t / 64] & (1 << (t % 64)) == 0 {{ return Err(CodeError::BadJump {{ pc, target }}); }} }}");
    // @ref LLP 1017.003 D5: a `Map`/`Filter` callback body runs from its
    // opcode to its end once per item. No jump leaves a body, none lands
    // inside one from outside (its end is fine: a branch around it), and
    // bodies nest, so each run ends at its end.
    let _ = writeln!(w, "        for &(b, end) in bodies.iter() {{ for &(pc, target) in jumps.iter() {{ let t = target as usize; let inside = b < pc && pc < end; if (inside && t > end) || (!inside && b < t && t < end) {{ return Err(CodeError::BadJump {{ pc, target }}); }} }} }}");
    w.push_str("        Ok(())\n    }\n");
}

/// One match arm per operand layout, so checking an instruction interprets no layout table.
fn write_operand_arms(w: &mut String, all_enums: &[(String, Vec<String>)], opcodes: &[Opcode]) {
    let mut arms = BTreeMap::<String, Vec<String>>::new();
    for op in opcodes {
        let mut arm = String::new();
        for operand in &op.operands {
            let _ = match parse_codec(operand) {
                Codec::U8 => write!(arm, "r.u8().map_err(cut)?; "),
                Codec::U16 => write!(arm, "r.u16().map_err(cut)?; "),
                Codec::U32 => {
                    let body = matches!(op.name.as_str(), "Map" | "Filter");
                    let _ = write!(arm, "let v = r.u32().map_err(cut)?; ");
                    if body || op.name.starts_with("Jump") {
                        let _ = write!(arm, "jumps.push((pc, v)); ");
                    }
                    if body {
                        let _ = write!(arm, "bodies.push((pc, v as usize)); ");
                    }
                    write!(arm, "let _ = v; ")
                }
                Codec::F64 => write!(
                    arm,
                    "if !r.f64().map_err(cut)?.is_finite() {{ return Err(CodeError::NonFinite {{ pc }}); }} "
                ),
                Codec::Str => write!(arm, "{}", index_check("strings")),
                Codec::Enum(name) => {
                    assert!(all_enums.iter().any(|(known, _)| *known == name));
                    write!(arm, "let v = r.u8().map_err(cut)?; if {name}::from_wire(v).is_none() {{ return Err(CodeError::BadEnum {{ pc, name: \"{name}\", value: v }}); }} ")
                }
                Codec::Idx(table) => {
                    arm.push_str(&index_check(&table));
                    if op.name == "CallActionProp" {
                        arm.push_str("if self.component_use_actions.is_empty() || self.component_action_prop(ActionsId(v)).is_none() { return Err(CodeError::BadIndex { pc, table: \"component_use_actions\", index: v }); } ");
                    }
                    if op.format_extension.as_deref() == Some("resource_pages") {
                        arm.push_str("if !PAGES || self.pagination(ResourcesId(v)).is_none() { return Err(CodeError::BadIndex { pc, table: \"resource_pages\", index: v }); } ");
                    }
                    Ok(())
                }
                _ => unreachable!(),
            };
        }
        arms.entry(arm)
            .or_default()
            .push(format!("Opcode::{}", op.name));
    }
    for (arm, ops) in arms {
        let _ = writeln!(w, "                {} => {{ {arm}}}", ops.join(" | "));
    }
}

fn index_check(table: &str) -> String {
    format!("let v = r.u32().map_err(cut)?; if v as usize >= self.{table}.len() {{ return Err(CodeError::BadIndex {{ pc, table: \"{table}\", index: v }}); }} ")
}
