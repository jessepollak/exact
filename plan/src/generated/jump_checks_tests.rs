use super::{Code, JumpChecks};

fn hash(c: Code) -> u64 {
    ((u64::from(c.offset) << 32) | u64::from(c.len)).wrapping_mul(0x9e37_79b9_7f4a_7c15)
}

#[test]
fn colliding_bodies_that_alternate_are_each_checked_once() {
    // The two share a slot in the first table and in a 512-entry direct-mapped cache,
    // which would check both again at every turn.
    let slots = |c| ((hash(c) >> 32) & 63, (hash(c) >> 55) & 511);
    let a = Code { offset: 8, len: 8 };
    let b = (2..)
        .map(|i| Code {
            offset: i * 8,
            len: 8,
        })
        .find(|&c| slots(c) == slots(a))
        .unwrap();
    let mut checks = JumpChecks::default();
    assert!(checks.first(a));
    assert!(checks.first(b));
    for _ in 0..3 {
        assert!(!checks.first(a));
        assert!(!checks.first(b));
    }

    // Growing the table keeps what the pass has met.
    let more = |i| Code { offset: i, len: 1 };
    assert!((0..1000).all(|i| checks.first(more(i))));
    assert!((0..1000).all(|i| !checks.first(more(i))));
    assert!(!checks.first(a) && !checks.first(b));
}

#[test]
fn the_zero_range_is_always_checked() {
    let mut checks = JumpChecks::default();
    let zero = Code { offset: 0, len: 0 };
    assert!(checks.first(zero));
    assert!(checks.first(zero));
}
