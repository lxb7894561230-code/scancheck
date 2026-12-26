///|
fn contract() -> @scancheck.Contract {
  {
    source_frame: "camera",
    target_frame: "base",
    source_unit: "m",
    rotation_wxyz: [0.5.sqrt(), 0.0, 0.0, 0.5.sqrt()],
    translation_mm: [100.0, 200.0, 300.0],
    bounds_min_mm: [-110.0, 190.0, 290.0],
    bounds_max_mm: [110.0, 310.0, 410.0],
    min_finite_ratio: 1.0,
    max_outside_ratio: 0.0,
    anchor_tolerance_mm: 0.01,
    anchors: [
      { point_index: 0, expected_mm: [100.0, 300.0, 300.0], },
      { point_index: 1, expected_mm: [-100.0, 200.0, 300.0], },
      { point_index: 2, expected_mm: [100.0, 200.0, 300.0], },
    ],
  }
}

///|
fn fixture(mode : @pcd.Encoding, fourth : Double) -> Bytes raise {
  let layout = @pcd.layout([
    ("z", F64, 1),
    ("x", F64, 1),
    ("intensity", U16, 1),
    ("y", F64, 1),
  ])
  let meta = @pcd.metadata(layout, 2, 2, viewpoint=[
    999.0, 999.0, 999.0, 1.0, 0.0, 0.0, 0.0,
  ])
  let cloud = @pcd.from_rows(meta, [
    [Real(0.0), Real(0.1), Unsigned(7U), Real(0.0)],
    [Real(0.0), Real(0.0), Unsigned(8U), Real(0.2)],
    [Real(0.0), Real(0.0), Unsigned(9U), Real(0.0)],
    [Real(fourth), Real(0.05), Unsigned(10U), Real(0.1)],
  ])
  @pcd.encode(cloud, mode)
}

///|
test "ASCII, binary and LZF produce identical acceptance" {
  for mode in [@pcd.Ascii, @pcd.Binary, @pcd.BinaryCompressed] {
    let r = @scancheck.audit_bytes(fixture(mode, 0.1), contract())
    assert_eq(r.status, "pass")
    assert_eq(r.point_count, 4)
    assert_eq(r.finite_points, 4)
    assert_eq(r.outside_points, 0)
    assert_eq(r.viewpoint_used, false)
    assert_true(r.anchors.iter().all(a => a.passed))
    let hi = r.observed_max_mm.unwrap()
    assert_true((hi[2] - 400.0).abs() < 1.0e-6)
  }
}

///|
test "metres incorrectly labelled millimetres fail reference witness" {
  let p = { ..contract(), source_unit: "mm", }
  let r = @scancheck.audit_bytes(fixture(Ascii, 0.1), p)
  assert_eq(r.status, "fail")
  assert_true(r.issues.contains("ANCHOR_MISMATCH:0"))
}

///|
test "inverse quaternion fails known anchors" {
  let p = { ..contract(), rotation_wxyz: [0.5.sqrt(), 0.0, 0.0, -0.5.sqrt()], }
  let r = @scancheck.audit_bytes(fixture(Binary, 0.1), p)
  assert_eq(r.status, "fail")
  assert_false(r.anchors[0].passed)
}

///|
test "outlier is not hidden by good anchors" {
  let r = @scancheck.audit_bytes(fixture(Binary, 1.0), contract())
  assert_eq(r.status, "fail")
  assert_eq(r.outside_points, 1)
  assert_true(r.issues.contains("OUTSIDE_ENVELOPE"))
}

///|
test "invalid complete XYZ counted by row" {
  let r = @scancheck.audit_bytes(fixture(Binary, 0.0 / 0.0), contract())
  assert_eq(r.status, "fail")
  assert_eq(r.invalid_points, 1)
  assert_true(r.issues.contains("FINITE_RATIO_TOO_LOW"))
}

///|
test "no anchors cannot establish verified transform" {
  let p = { ..contract(), anchors: [], }
  let r = @scancheck.audit_bytes(fixture(Ascii, 0.1), p)
  assert_eq(r.status, "unverified")
  assert_true(r.issues.contains("INSUFFICIENT_INDEPENDENT_ANCHORS"))
}

///|
test "two checked anchors are still insufficient" {
  let c = contract()
  let p = { ..c, anchors: [c.anchors[0], c.anchors[1]], }
  assert_eq(
    @scancheck.audit_bytes(fixture(Binary, 0.1), p).status,
    "unverified",
  )
}

///|
test "unknown unit fails closed" {
  let p = { ..contract(), source_unit: "unknown", }
  let result = Ok(@scancheck.audit_bytes(fixture(Ascii, 0.1), p)) catch {
    e => Err(e)
  }
  assert_true(result is Err(_))
}

///|
test "nonrigid quaternion fails closed" {
  let p = { ..contract(), rotation_wxyz: [2.0, 0.0, 0.0, 0.0], }
  assert_true(
    (Ok(@scancheck.audit_bytes(fixture(Binary, 0.1), p)) catch { e => Err(e) })
    is Err(_),
  )
}

///|
test "same-frame double transform rejected" {
  let p = { ..contract(), source_frame: "base", }
  assert_true(
    (Ok(@scancheck.audit_bytes(fixture(Binary, 0.1), p)) catch { e => Err(e) })
    is Err(_),
  )
}

///|
test "duplicate point anchors rejected" {
  let c = contract()
  let p = { ..c, anchors: [c.anchors[0], c.anchors[0]], }
  assert_true(
    (Ok(@scancheck.audit_bytes(fixture(Binary, 0.1), p)) catch { e => Err(e) })
    is Err(_),
  )
}

///|
test "out of range anchor rejected" {
  let p = {
    ..contract(),
    anchors: [{ point_index: 5, expected_mm: [0.0, 0.0, 0.0], }],
  }
  assert_true(
    (Ok(@scancheck.audit_bytes(fixture(Binary, 0.1), p)) catch { e => Err(e) })
    is Err(_),
  )
}

///|
test "invalid thresholds fail closed" {
  let p = { ..contract(), min_finite_ratio: 0.0, }
  assert_true(
    (Ok(@scancheck.audit_bytes(fixture(Binary, 0.1), p)) catch { e => Err(e) })
    is Err(_),
  )
}

///|
test "truncated payload refuses false green" {
  let good = fixture(Binary, 0.1)
  let truncated = good[:good.length() - 1].to_owned()
  assert_true(
    (Ok(@scancheck.audit_bytes(truncated, contract())) catch { e => Err(e) })
    is Err(_),
  )
}

///|
test "missing coordinate field rejected" {
  let layout = @pcd.layout([("x", F32, 1), ("y", F32, 1)])
  let cloud = @pcd.from_rows(@pcd.metadata(layout, 1, 1), [
    [Single(1.0), Single(2.0)],
  ])
  assert_true(
    (Ok(@scancheck.audit_bytes(@pcd.encode(cloud, Ascii), contract())) catch {
      e => Err(e)
    })
    is Err(_),
  )
}
