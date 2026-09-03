using Dates
using LabBatching

samples = Sample[
    Sample(1, 10 * 60, 0, "ward-a", 9 * 60, vital),
    Sample(2, 11 * 60, 0, "ward-a", 18 * 60, vital),
    Sample(3, 12 * 60, 0, "ward-b", 10 * 60, statim),
]
day = DailySamples(samples, Date(2025, 1, 1), 1)
instance = Instance(day, 56, 15 * 60)

milp_policy(sim, state, policy_state) =
    milp_algorithm(sim, state, policy_state, nothing, 40 * 60)
online = run_simulation(instance, milp_policy; time_horizon=Hour(2))

milp_uj_policy(sim, state, policy_state) =
    milp_uj_algorithm(sim, state, policy_state, nothing, 40 * 60)
online_uj = run_simulation(instance, milp_uj_policy; time_horizon=Hour(2))

println("Stochastic online batches: ", collect(online.batches))
println("Stochastic online UJ batches: ", collect(online_uj.batches))
println("Perfect-knowledge Lmax batches: ", solve_Lmax(instance))
println(
    "Perfect-knowledge sum/max/max batches: ",
    solve_Lmax(instance; algvital=solve_∑patientTAT_milp),
)
