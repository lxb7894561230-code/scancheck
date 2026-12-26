///|
fn read_bounded(path : String, limit : Int64) -> Bytes raise {
  let f = @fs.open(path, mode=ReadOnly)
  defer f.close()
  if f.kind() is Regular {
    let n = f.size()
    if n < 0L || n > limit {
      fail("file outside supported size: " + path)
    }
    let data = f.read_exactly(n.to_int())
    if f.size() != n {
      fail("file changed during read")
    }
    data
  } else {
    fail("input must be regular file: " + path)
  }
}

///|
fn main {
  let args = @env.args()
  if args.length() != 3 {
    println("Usage: scancheck <cloud.pcd> <contract.json>")
    @env.exit(64)
  }
  try {
    let raw = read_bounded(args[2], 1_048_576L)
    let p = @lib.parse_contract(@utf8.decode(raw[:]))
    let data = read_bounded(args[1], 134_217_728L)
    let report = @lib.audit_bytes(data, p)
    println(@json.to_json(report).stringify(indent=2))
    if report.status == "fail" {
      @env.exit(2)
    }
    if report.status == "unverified" {
      @env.exit(3)
    }
  } catch {
    e => {
      println(
        @json.to_json({ "status": "error", "message": e.to_string() }).stringify(
          indent=2,
        ),
      )
      @env.exit(1)
    }
  }
}
