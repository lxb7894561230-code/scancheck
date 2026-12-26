///|
/// All positions in this contract are millimetres unless explicitly named otherwise.
#derive(FromJson, ToJson)
pub(all) struct Anchor {
  point_index : Int32
  expected_mm : Array[Double]
}

///|
#derive(FromJson, ToJson)
pub(all) struct Contract {
  source_frame : String
  target_frame : String
  source_unit : String
  rotation_wxyz : Array[Double]
  translation_mm : Array[Double]
  bounds_min_mm : Array[Double]
  bounds_max_mm : Array[Double]
  min_finite_ratio : Double
  max_outside_ratio : Double
  anchor_tolerance_mm : Double
  anchors : Array[Anchor]
}

///|
#derive(ToJson)
pub(all) struct AnchorResult {
  point_index : Int32
  expected_mm : Array[Double]
  observed_mm : Array[Double]?
  residual_mm : Double?
  passed : Bool
}

///|
#derive(ToJson)
pub(all) struct AuditReport {
  status : String
  source_frame : String
  target_frame : String
  source_unit : String
  point_count : Int32
  finite_points : Int32
  invalid_points : Int32
  outside_points : Int32
  finite_ratio : Double
  outside_ratio : Double?
  observed_min_mm : Array[Double]?
  observed_max_mm : Array[Double]?
  anchors : Array[AnchorResult]
  issues : Array[String]
  viewpoint_used : Bool
}

///|
#derive(ToJson)
pub(all) suberror AuditError {
  InvalidContract(String)
  InvalidCloud(String)
}

///|
fn finite(x : Double) -> Bool {
  !x.is_nan() && !x.is_inf()
}

///|
fn finite_vector(a : Array[Double], n : Int32) -> Bool {
  a.length() == n && a.iter().all(x => finite(x) && x.abs() <= 1.0e12)
}

///|
fn scale(unit : String) -> Double raise AuditError {
  match unit {
    "m" => 1000.0
    "cm" => 10.0
    "mm" => 1.0
    _ => raise InvalidContract("source_unit must explicitly be m, cm or mm")
  }
}

///|
fn require_contract(p : Contract) -> Unit raise AuditError {
  if p.source_frame.trim().is_empty() || p.target_frame.trim().is_empty() {
    raise InvalidContract("source and target frames must be explicitly named")
  }
  let _ = scale(p.source_unit)
  if !finite_vector(p.rotation_wxyz, 4) ||
    !finite_vector(p.translation_mm, 3) ||
    !finite_vector(p.bounds_min_mm, 3) ||
    !finite_vector(p.bounds_max_mm, 3) {
    raise InvalidContract("invalid vector, dimensions or non-finite value")
  }
  let q = p.rotation_wxyz
  let norm2 = q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3]
  if (norm2 - 1.0).abs() > 1.0e-6 {
    raise InvalidContract("rotation_wxyz must be a normalized quaternion")
  }
  if p.source_frame == p.target_frame &&
    (
      (q[0].abs() - 1.0).abs() > 1.0e-9 ||
      q[1].abs() + q[2].abs() + q[3].abs() > 1.0e-9 ||
      p.translation_mm.iter().any(v => v.abs() > 1.0e-9)
    ) {
    raise InvalidContract("a transform from a frame to itself must be identity")
  }
  for i in 0..<3 {
    if p.bounds_min_mm[i] >= p.bounds_max_mm[i] {
      raise InvalidContract("bounds must be strictly increasing")
    }
  }
  if !finite(p.min_finite_ratio) ||
    p.min_finite_ratio <= 0.0 ||
    p.min_finite_ratio > 1.0 ||
    !finite(p.max_outside_ratio) ||
    p.max_outside_ratio < 0.0 ||
    p.max_outside_ratio > 1.0 ||
    !finite(p.anchor_tolerance_mm) ||
    p.anchor_tolerance_mm <= 0.0 ||
    p.anchor_tolerance_mm > 1.0e9 {
    raise InvalidContract("invalid acceptance thresholds")
  }
  if p.anchors.length() > 256 {
    raise InvalidContract("at most 256 anchors")
  }
  let indexes : Map[Int32, Bool] = Map([])
  for a in p.anchors {
    if a.point_index < 0 ||
      indexes.contains(a.point_index) ||
      !finite_vector(a.expected_mm, 3) {
      raise InvalidContract(
        "anchor indexes must be unique nonnegative and expected_mm finite",
      )
    }
    indexes[a.point_index] = true
  }
}

///|
pub fn parse_contract(raw : String) -> Contract raise {
  let value = @json.parse(raw, reject_duplicate_keys=true)
  let p : Contract = @json.from_json(value)
  require_contract(p)
  p
}

///|
fn coordinate(v : @pcd.Value) -> Double {
  match v {
    Signed(n) => n.to_double()
    Unsigned(n) => n.to_double()
    Single(n) => n.to_double()
    Real(n) => n
  }
}

///|
fn norm(x : Double, y : Double, z : Double) -> Double {
  let m = x.abs().max(y.abs()).max(z.abs())
  if m == 0.0 {
    0.0
  } else if !finite(m) {
    m
  } else {
    m * (x / m * (x / m) + y / m * (y / m) + z / m * (z / m)).sqrt()
  }
}

///|
fn transform(
  p : Contract,
  k : Double,
  x : Double,
  y : Double,
  z : Double,
) -> Array[Double] {
  let (x, y, z) = (x * k, y * k, z * k)
  let q = p.rotation_wxyz
  let w = q[0]
  let (a, b, c) = (q[1], q[2], q[3])
  let n = w * w + a * a + b * b + c * c
  let (tx, ty, tz) = (
    2.0 * (b * z - c * y),
    2.0 * (c * x - a * z),
    2.0 * (a * y - b * x),
  )
  [
    x + (w * tx + b * tz - c * ty) / n + p.translation_mm[0],
    y + (w * ty + c * tx - a * tz) / n + p.translation_mm[1],
    z + (w * tz + a * ty - b * tx) / n + p.translation_mm[2],
  ]
}

///|
fn distance(a : Array[Double], b : Array[Double]) -> Double {
  norm(a[0] - b[0], a[1] - b[1], a[2] - b[2])
}

///|
/// Require a reference triangle whose baseline and altitude exceed 2x tolerance.
/// This guards against claiming transform verification from one point or a line.
fn spread(points : Array[Array[Double]], tol : Double) -> Bool {
  if points.length() < 3 {
    return false
  }
  let a = points[0]
  let mut far = 0
  let mut longest = 0.0
  for i in 1..<points.length() {
    let d = distance(a, points[i])
    if d > longest {
      longest = d
      far = i
    }
  }
  if longest <= 2.0 * tol {
    return false
  }
  let b = points[far]
  let (ux, uy, uz) = (
    (b[0] - a[0]) / longest,
    (b[1] - a[1]) / longest,
    (b[2] - a[2]) / longest,
  )
  for c in points {
    let (vx, vy, vz) = (c[0] - a[0], c[1] - a[1], c[2] - a[2])
    let h = norm(uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx)
    if h > 2.0 * tol {
      return true
    }
  }
  false
}

///|
/// Decode PCD with MoonPCD; this module adds engineering acceptance, not another decoder.
/// VIEWPOINT is intentionally never used as a guessed coordinate transform.
pub fn audit_bytes(data : Bytes, p : Contract) -> AuditReport raise {
  require_contract(p)
  let k = scale(p.source_unit)
  let cloud = @pcd.decode(data)
  let n = cloud.meta.points
  for name in ["x", "y", "z"] {
    match cloud.meta.layout.field(name) {
      Some(f) =>
        if f.count != 1 {
          raise InvalidCloud("XYZ fields must be scalar")
        }
      None => raise InvalidCloud("missing XYZ coordinate: " + name)
    }
  }
  if n <= 0 {
    raise InvalidCloud("empty point cloud")
  }
  let index_to_anchor : Map[Int32, Int32] = Map([])
  let observations : Array[Array[Double]?] = Array::make(
    p.anchors.length(),
    None,
  )
  for i in 0..<p.anchors.length() {
    let idx = p.anchors[i].point_index
    if idx >= n {
      raise InvalidContract("anchor index outside file")
    }
    index_to_anchor[idx] = i
  }
  let lo = [0.0, 0.0, 0.0]
  let hi = [0.0, 0.0, 0.0]
  let mut valid = 0
  let mut outside = 0
  for i in 0..<n {
    let x = coordinate(cloud.get(i, "x"))
    let y = coordinate(cloud.get(i, "y"))
    let z = coordinate(cloud.get(i, "z"))
    if !finite(x) || !finite(y) || !finite(z) {
      continue
    }
    let v = transform(p, k, x, y, z)
    if !finite_vector(v, 3) {
      continue
    }
    let mut out = false
    for j in 0..<3 {
      if valid == 0 || v[j] < lo[j] {
        lo[j] = v[j]
      }
      if valid == 0 || v[j] > hi[j] {
        hi[j] = v[j]
      }
      if v[j] < p.bounds_min_mm[j] || v[j] > p.bounds_max_mm[j] {
        out = true
      }
    }
    valid += 1
    if out {
      outside += 1
    }
    if index_to_anchor.get(i) is Some(j) {
      observations[j] = Some(v)
    }
  }
  let issues : Array[String] = []
  let finite_ratio = valid.to_double() / n.to_double()
  let outside_ratio = if valid > 0 {
    Some(outside.to_double() / valid.to_double())
  } else {
    None
  }
  if finite_ratio < p.min_finite_ratio {
    issues.push("FINITE_RATIO_TOO_LOW")
  }
  if valid == 0 {
    issues.push("NO_VALID_XYZ")
  }
  if outside_ratio is Some(r) && r > p.max_outside_ratio {
    issues.push("OUTSIDE_ENVELOPE")
  }
  let results : Array[AnchorResult] = []
  let refs : Array[Array[Double]] = []
  let actual : Array[Array[Double]] = []
  for i in 0..<p.anchors.length() {
    let a = p.anchors[i]
    refs.push(a.expected_mm)
    let observed = observations[i]
    let residual = match observed {
      Some(v) => {
        actual.push(v)
        Some(distance(v, a.expected_mm))
      }
      None => None
    }
    let passed = residual is Some(r) && r <= p.anchor_tolerance_mm
    if !passed {
      issues.push("ANCHOR_MISMATCH:" + a.point_index.to_string())
    }
    results.push({
      point_index: a.point_index,
      expected_mm: a.expected_mm,
      observed_mm: observed,
      residual_mm: residual,
      passed,
    })
  }
  let unverified = !spread(refs, p.anchor_tolerance_mm) ||
    !spread(actual, p.anchor_tolerance_mm)
  let status = if !issues.is_empty() {
    "fail"
  } else if unverified {
    "unverified"
  } else {
    "pass"
  }
  if unverified {
    issues.push("INSUFFICIENT_INDEPENDENT_ANCHORS")
  }
  {
    status,
    source_frame: p.source_frame,
    target_frame: p.target_frame,
    source_unit: p.source_unit,
    point_count: n,
    finite_points: valid,
    invalid_points: n - valid,
    outside_points: outside,
    finite_ratio,
    outside_ratio,
    observed_min_mm: if valid > 0 {
      Some(lo)
    } else {
      None
    },
    observed_max_mm: if valid > 0 {
      Some(hi)
    } else {
      None
    },
    anchors: results,
    issues,
    viewpoint_used: false,
  }
}
