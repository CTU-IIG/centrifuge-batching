# Released simulation data

`instances` contains 3,100 enriched daily simulation instances serialized by
Julia. Load them together with their companion vital transport-time bounds by
running:

```julia
using LabBatching
data = load_data(joinpath(pkgdir(LabBatching), "data"))
```

Each numbered `.jls` file contains one `DailySamples` object. A daily object
contains its calendar date, its generated sequential day identifier, and a
vector of `Sample` objects with the following fields:

- `id`: generated sequential identifier within the simulated day
- `time_requested`: registration time in seconds since midnight
- `time_arrived`: arrival time in seconds since midnight
- `department`: anonymized code `D001`--`D046`
- `duration`: estimated analytical processing time in seconds
- `priority`: `routine`, `statim`, or `vital`

`vital_transport_bounds.csv` contains the lower and upper bounds, in seconds,
of the uniform transport-time distribution for each anonymized department with
vital samples. Its `DEFAULT` row is the fallback bound.
