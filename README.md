# Supplementary code

This directory contains the minimal Julia implementation accompanying:

> Antonin Novak, Andrzej Gnatowski, and Premysl Sucha (2026),
> "Urgent samples in clinical laboratories: stochastic batching to minimize
> patient turnaround time," *Health Care Management Science* 29(2), article 16.
> <https://doi.org/10.1007/s10729-026-09756-8>

It contains the data structures, discrete-event simulation, online batching
algorithms, stochastic optimization models, and perfect-knowledge algorithms.
It also contains the enriched simulation instances used by the experiments and
the vital transport-time bounds required by the stochastic policies.

## Requirements

- Julia 1.11 (the study used Julia 1.11.5)
- Gurobi 11.0.3 and a valid Gurobi license

The package initializes a Gurobi environment when `LabBatching` is loaded, so a
working license is required even when running a simulation that does not solve
an optimization model. More modern versions of tools may work after some work,
but are untested.

From this directory, instantiate the package with:

```julia
import Pkg
Pkg.instantiate()
```

Run the examples from a shell with:

```sh
julia --project=. examples/minimal_simulation.jl
julia --project=. examples/optimization_models.jl
julia --project=. examples/load_data.jl
```

Load the released data with:

```julia
using LabBatching

data = load_data(joinpath(pkgdir(LabBatching), "data"))
instances = data.instances
vital_transport_bounds = data.vital_transport_bounds

stochastic_policy(sim, state, policy_state) = milp_algorithm(
    sim, state, policy_state, vital_transport_bounds, 0, -1, true, 200.0
)
state = run_simulation(first(instances), stochastic_policy)
```

## Minimal API example

```julia
using Dates
using LabBatching

samples = Sample[
    Sample(1, 10 * 60, 0, "ward-a", 9 * 60, routine),
    Sample(2, 11 * 60, 0, "ward-b", 8 * 60, vital),
]
day = DailySamples(samples, Date(2025, 1, 1), 1)
instance = Instance(day, 56, 15 * 60)

state = run_simulation(instance, sota_algorithm; time_horizon=Hour(2))
println(collect(state.batches))
```

Times in `Sample` are seconds from midnight. The integer constructor takes
`time_requested` followed by a transport duration; `time_arrived` is computed
as their sum. `run_simulation` returns a `SystemState`, whose
`batches` field stores `(start_time, sample_ids)` tuples.

The main public entry points are:

- simulation: `run_simulation`
- online policies: `run_afap_algorithm`, `sota_algorithm`,
  `sota_vital_priority_with_timeout_algorithm`, `milp_algorithm`, and
  `milp_uj_algorithm`
- perfect-knowledge method: `solve_Lmax`, with
  `solve_∑patientTAT_milp` as the optional total-TAT vital-stage subroutine

## Data
`data/instances` contains 3,100 enriched daily simulation instances used in
the experiments.

Department labels have been replaced consistently by neutral codes of the form
`D001`, `D002`, and so on. The same codes are used in `data/vital_transport_bounds.csv`, which contains the lower and
upper vital transport-time bounds, in seconds, required by the stochastic
policies. There are 46 anonymized department codes in the instances; 23 occur
among vital samples and therefore have department-specific bounds.
