using Dates
using LabBatching

samples = Sample[
    Sample(1, 10 * 60, 0, "ward-a", 9 * 60, routine),
    Sample(2, 11 * 60, 0, "ward-a", 18 * 60, vital),
    Sample(3, 12 * 60, 0, "ward-b", 10 * 60, statim),
]
day = DailySamples(samples, Date(2025, 1, 1), 1)
instance = Instance(day, 56, 15 * 60)

state = run_simulation(instance, sota_algorithm; time_horizon=Hour(2))

println("Batches (start time in seconds, sample identifiers):")
foreach(println, state.batches)
