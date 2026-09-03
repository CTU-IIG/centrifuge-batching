struct OptimizationTimeoutError <: Exception
    message::String
    time_limit::Float64
    status::MOI.TerminationStatusCode
end

function addMaxConstraint(model, lhv::VariableRef, rhv, constant::Real; name="")
  return GRBaddgenconstrMax(
    model.moi_backend, name,
    Int32(lhv.index.value - 1),
    Int32(length(rhv)),
    convert(Vector{Int32}, map(x -> x.index.value - 1, rhv)),
    Float64(constant)
  )
end

function addPwlConstraint(model, xvar, yvar, xpts, ypts; name="")
  return GRBaddgenconstrPWL(
    model.moi_backend, name,
    Int32(xvar.index.value - 1),
    Int32(yvar.index.value - 1),
    Int32(length(xpts)),
    convert(Vector{Float64}, xpts),
    convert(Vector{Float64}, ypts)
  )
end

# The model considers two future batches and assumes that the considered vital
# samples can be accommodated within that horizon.

# Given the selected dispatch time, currently available samples can be loaded
# greedily. The policy is reevaluated at every event and at that dispatch time.

function gsolve_tardy_minimization(
  stat::SystemState,
  current_time::Real,
  considered_priorities=[vital::SamplePriority],
  distributions=nothing,
  sample_duedate_sec::Int=40 * 60,
  narrow_mins::Real=-1,
  hiearchical_opt::Bool=false,
  alpha_slope::Float64=1.0
)

  𝒜 = filter(
    id -> stat.samples[id].priority ∈ considered_priorities,
    collect(stat.available ∪ stat.in_centrifuge)
  )
  𝒯 = filter(
    id -> stat.samples[id].priority ∈ considered_priorities,
    collect(stat.in_transit)
  )

  ordered_time = Vector{Int}(undef, maximum(x -> x.id, stat.samples))
  due_dates = Vector{Int}(undef, maximum(x -> x.id, stat.samples))
  sample_duration = Vector{Int}(undef, maximum(x -> x.id, stat.samples))
  for sample ∈ stat.samples
    ordered_time[sample.id] = sample.time_requested
    sample_duration[sample.id] = sample.duration
    due_dates[sample.id] = ordered_time[sample.id] + sample_duedate_sec
  end
  capacity = stat.centrifuge_capacity
  spin_duration = stat.centrifuging_time

  # If no considered sample is currently available, reevaluate after ten seconds.
  if length(𝒜) == 0
    return current_time + 10, []
  end

  model = direct_model(Gurobi.Optimizer(GUROBI_ENV[]))
  set_attribute(model, "OutputFlag", 0)
  set_attribute(model, "TimeLimit", 10)

  @variables(model, begin
    sb_1 ≥ current_time
    sb_2 ≥ current_time

    c[𝒜] ≥ current_time      # completion times of available samples
    L[𝒜] ≥ -Inf              # lateness
    expL1[𝒯] ≥ -Inf          # expected lateness
    expL2[𝒯] ≥ -Inf          # expected lateness
    0 ≤ T[𝒜]                 # tardiness

    0 ≤ U[𝒜], Bin                 # late-sample indicators
    0 ≤ expT1[𝒯]             # expected tardiness
    0 ≤ expT2[𝒯]             # expected tardiness
    0 ≤ expU1[𝒯], Bin             # first-batch late-sample indicators
    0 ≤ expU2[𝒯], Bin             # second-batch late-sample indicators

    y1[𝒜], Bin               # sample-to-batch indicators
    y2[𝒜], Bin               # sample-to-batch indicators

    y2_transit[𝒯], Bin
    1 ≥ pr1[𝒯] ≥ 0           # probability of availability for the first batch
    1 ≥ pr2[𝒯] ≥ 0           # complementary probability for the second batch
    0 ≤ pr_slack             # second-batch expected-capacity slack
    0 ≤ deadline_slack[𝒜]        # available-sample deadline slack
    0 ≤ deadline_slack_transit[𝒯]        # in-transit-sample deadline slack
    1 ≥ pr1_objective[𝒯] ≥ 0 # effective first-batch probability after the postponement decision
    1 ≥ pr2_objective[𝒯] ≥ 0 # effective second-batch probability after the postponement decision
  end)

  @constraints(model, begin
    [i ∈ 𝒜], L[i] == c[i] - due_dates[i]     # lateness
    [i ∈ 𝒯], expL1[i] == sb_1 + spin_duration + sample_duration[i] - due_dates[i] # expected lateness
    [i ∈ 𝒯], expL2[i] == sb_2 + spin_duration + sample_duration[i] - due_dates[i] # expected lateness
    [i ∈ 𝒯], pr1[i] == 1 - pr2[i]   # partition probability between the two batches
    sb_1 ≥ current_time  # batch start times
    sb_2 ≥ sb_1 + spin_duration  # batch start times
    (length(y1) == 0 ? 0.0 : sum(y1)) + (length(pr1_objective) == 0 ? 0.0 : sum(pr1_objective)) ≤ capacity
    (length(y2) == 0 ? 0.0 : sum(y2)) + (length(pr2_objective) == 0 ? 0.0 : sum(pr2_objective)) ≤ capacity + pr_slack


    [i ∈ 𝒜], y1[i] + y2[i] == 1  # available samples need to pick a batch
    [i ∈ 𝒜], y1[i] => {c[i] == sb_1 + spin_duration + sample_duration[i]} # completion times of samples
    [i ∈ 𝒜], y2[i] => {c[i] == sb_2 + spin_duration + sample_duration[i]} # completion times of samples
    [i ∈ 𝒯], y2_transit[i] => {pr1_objective[i] == 0}
    [i ∈ 𝒯], y2_transit[i] => {pr2_objective[i] == 1}
    [i ∈ 𝒯], ¬y2_transit[i] => {pr1_objective[i] == pr1[i]}
    [i ∈ 𝒯], ¬y2_transit[i] => {pr2_objective[i] == pr2[i]}

    # Link tardiness to the binary late-sample indicators.
    [i ∈ 𝒜], T[i] <= 80 * 60 * U[i]
    [i ∈ 𝒯], pr1_objective[i] * expT1[i] <= 80 * 60 * expU1[i]
    [i ∈ 𝒯], pr2_objective[i] * expT2[i] <= 80 * 60 * expU2[i]

    # Soft patient-TAT deadline constraints.
    [i ∈ 𝒜], c[i] - ordered_time[i] <= 55 * 60 + 60 * deadline_slack[i]
    [i ∈ 𝒯], pr1_objective[i] * (sb_1 + spin_duration + sample_duration[i] - ordered_time[i]) + pr2_objective[i] * (sb_2 + spin_duration + sample_duration[i] - ordered_time[i]) <= 55 * 60 + 60 * deadline_slack_transit[i]
  end)


  for i ∈ 𝒜
    addMaxConstraint(model, T[i], [L[i]], 0.0)
  end # tardiness
  for i ∈ 𝒯
    addMaxConstraint(model, expT1[i], [expL1[i]], 0.0)
  end # tardiness
  for i ∈ 𝒯
    addMaxConstraint(model, expT2[i], [expL2[i]], 0.0)
  end # tardiness

  # Piecewise-linear transport-time CDF for each sample in transit.
  for i ∈ 𝒯
    if !isnothing(distributions)
      department = stat.samples[i].department
      distribution = distributions[getkey(distributions, department, "DEFAULT")]
      lb = minimum(distribution) / 60
      ub = maximum(distribution) / 60
    else  # Baseline transport-time bounds when distributions are not specified.
      lb = 12
      ub = 22
    end

    # For sensitivity experiments, narrow the interval around the simulated realization.
    if narrow_mins >= 0
      true_transport_time = (stat.samples[i].time_arrived - stat.samples[i].time_requested) / 60
      lb = max(lb, true_transport_time - narrow_mins)
      ub = min(ub, true_transport_time + narrow_mins)
    end

    if current_time < ordered_time[i] + lb * 60
      if lb < ub
        addPwlConstraint(model, sb_1, pr1[i],
          [ordered_time[i], ordered_time[i] + lb * 60 - 1,    # One second below the inclusive lower bound.
            ordered_time[i] + ub * 60, current_time + 70 * 60],
          [0, 0, 1, 1]
        )
      else
        addPwlConstraint(model, sb_1, pr1[i],
          [ordered_time[i], ordered_time[i] + lb * 60 - 1,
            ordered_time[i] + ub * 60, current_time + 70 * 60],
          [0, 0, 1, 1]
        )
      end
    else
      xpts = [current_time, min(current_time + 1, ordered_time[i] + ub * 60), ordered_time[i] + ub * 60, current_time + 70 * 60]
      if lb < ub
        ypts = [0, (current_time + 1 - ordered_time[i] - lb * 60) / (60 * (ub - lb)), 1, 1]
      else
        ypts = [0, 1, 1, 1]
      end
      addPwlConstraint(model, sb_1, pr1[i], xpts, ypts)
    end
  end

  if !hiearchical_opt
    @objective(model, Min,
      (length(T) == 0 ? 0.0 : sum(U))
      + (length(pr1_objective) == 0 && length(pr2_objective) == 0 ? 0.0 : sum(expU1 .+ expU2))
      + (length(deadline_slack) == 0 ? 0.0 : alpha_slope * 60 * sum(deadline_slack))
      + (length(deadline_slack_transit) == 0 ? 0.0 : alpha_slope * 60 * sum(deadline_slack_transit))
    )
  else
    # The small secondary term favors a later first-batch start.
    @objective(model, Min,
      (length(T) == 0 ? 0.0 : sum(U))
      + (length(pr1_objective) == 0 && length(pr2_objective) == 0 ? 0.0 : sum(expU1 .+ expU2))
      + (length(deadline_slack) == 0 ? 0.0 : alpha_slope * 60 * sum(deadline_slack))
      + (length(deadline_slack_transit) == 0 ? 0.0 : alpha_slope * 60 * sum(deadline_slack_transit))
      -
      0.01 * (sb_1 - current_time)
    )
  end
  set_optimizer_attribute(model, "NonConvex", 2)
  set_attribute(model, "MIPGapAbs", 1)
  optimize!(model)

  status = termination_status(model)
  if status == MOI.TIME_LIMIT
    throw(OptimizationTimeoutError("Optimization timed out.", 10.0, status))
  end

  batch_time = round(Int, JuMP.value(sb_1))
  batch_contents = filter(x -> (JuMP.value(y1[x]) > 0.5), 𝒜) |> collect

  if length(batch_contents) == 0
    batch_time = current_time + 10
    return batch_time, batch_contents
  end


  return batch_time, batch_contents
end

function gsolve(
    stat::SystemState, 
    current_time::Real, 
    considered_priorities=[vital::SamplePriority],
    distributions=nothing,
    sample_duedate_sec::Int=40*60,
    narrow_mins::Real=-1,
    hiearchical_opt::Bool=false,
    soft_penalty::Float64=1.0,
    soft_deadline::Float64=55.0*60
  )
 
  𝒜 = filter(
    id->stat.samples[id].priority ∈ considered_priorities, 
    collect(stat.available ∪ stat.in_centrifuge)
  )
  𝒯 = filter(
    id->stat.samples[id].priority ∈ considered_priorities, 
    collect(stat.in_transit)
  )
  
  ordered_time    = Vector{Int}(undef, maximum(x -> x.id, stat.samples))
  due_dates    = Vector{Int}(undef, maximum(x -> x.id, stat.samples))
  sample_duration = Vector{Int}(undef, maximum(x -> x.id, stat.samples))
  for sample ∈ stat.samples
    ordered_time[sample.id] = sample.time_requested
    sample_duration[sample.id] = sample.duration
    due_dates[sample.id] = ordered_time[sample.id] + sample_duedate_sec
  end
  capacity = stat.centrifuge_capacity
  spin_duration = stat.centrifuging_time

  # If no considered sample is currently available, reevaluate after ten seconds.
  if length(𝒜) == 0
    return current_time + 10, []
  end
  if length(𝒯) == 0
    return current_time, 𝒜
  end

  model = direct_model(Gurobi.Optimizer(GUROBI_ENV[])) 
  set_attribute(model, "OutputFlag", 0)
  set_attribute(model, "TimeLimit", 10)
  set_optimizer_attribute(model, "Threads", 4)

  @variables(model, begin
    sb_1 ≥ current_time
    sb_2 ≥ current_time
    c[𝒜] ≥ current_time      # completion times of available samples
    L[𝒜] ≥ -Inf              # lateness
    expL1[𝒯] ≥ -Inf          # expected lateness
    expL2[𝒯] ≥ -Inf          # expected lateness
    0 ≤ T[𝒜]                 # tardiness
    0 ≤ U[𝒜], Bin                 # late-sample indicators
    0 ≤ expT1[𝒯]             # expected tardiness
    0 ≤ expT2[𝒯]             # expected tardiness
    0 ≤ expU1[𝒯], Bin             # first-batch late-sample indicators
    0 ≤ expU2[𝒯], Bin             # second-batch late-sample indicators

    y1[𝒜], Bin               # sample-to-batch indicators
    y2[𝒜], Bin               # sample-to-batch indicators
    y2_transit[𝒯], Bin
    1 ≥ pr1[𝒯] ≥ 0           # probability of availability for the first batch
    1 ≥ pr2[𝒯] ≥ 0           # complementary probability for the second batch
    0 ≤ pr_slack             # second-batch expected-capacity slack
    0 ≤ deadline_slack[𝒜]        # available-sample deadline slack
    0 ≤ deadline_slack_transit[𝒯]        # in-transit-sample deadline slack
    1 ≥ pr1_objective[𝒯] ≥ 0 # effective first-batch probability after the postponement decision
    1 ≥ pr2_objective[𝒯] ≥ 0 # effective second-batch probability after the postponement decision
  end)

  @constraints(model, begin
    [i ∈ 𝒜], L[i] == c[i] - due_dates[i]     # lateness
    [i ∈ 𝒯], expL1[i] == sb_1 + spin_duration + sample_duration[i] - due_dates[i] # expected lateness
    [i ∈ 𝒯], expL2[i] == sb_2 + spin_duration + sample_duration[i] - due_dates[i] # expected lateness
    [i ∈ 𝒯], pr1[i] == 1 - pr2[i]   # partition probability between the two batches
    sb_1 ≥ current_time  # batch start times
    sb_2 ≥ sb_1 + spin_duration  # batch start times
    (length(y1) == 0 ? 0.0 : sum(y1)) + (length(pr1_objective) == 0 ? 0.0 : sum(pr1_objective)) ≤ capacity
    (length(y2) == 0 ? 0.0 : sum(y2)) + (length(pr2_objective) == 0 ? 0.0 : sum(pr2_objective)) ≤ capacity + pr_slack


    [i ∈ 𝒜], y1[i] + y2[i]  == 1  # available samples need to pick a batch
    [i ∈ 𝒜], y1[i] => {c[i] == sb_1 + spin_duration + sample_duration[i]} # completion times of samples
    [i ∈ 𝒜], y2[i] => {c[i] == sb_2 + spin_duration + sample_duration[i]} # completion times of samples
    [i ∈ 𝒯], y2_transit[i] => {pr1_objective[i] == 0}
    [i ∈ 𝒯], y2_transit[i] => {pr2_objective[i] == 1}
    [i ∈ 𝒯], ¬y2_transit[i] => {pr1_objective[i] == pr1[i]}
    [i ∈ 𝒯], ¬y2_transit[i] => {pr2_objective[i] == pr2[i]}

    # Soft patient-TAT deadline constraints.
    [i ∈ 𝒜], c[i] - ordered_time[i] <= soft_deadline + 60*deadline_slack[i]
    [i ∈ 𝒯], pr1_objective[i]*(sb_1 + spin_duration + sample_duration[i] - ordered_time[i]) + pr2_objective[i]*(sb_2 + spin_duration + sample_duration[i] - ordered_time[i]) <= soft_deadline + 60*deadline_slack_transit[i]
  end)


  for i ∈ 𝒜
    addMaxConstraint(model, T[i], [L[i]], 0.0)
  end # tardiness
  for i ∈ 𝒯
    addMaxConstraint(model, expT1[i], [expL1[i]], 0.0)
  end # tardiness
  for i ∈ 𝒯
    addMaxConstraint(model, expT2[i], [expL2[i]], 0.0)
  end # tardiness

  # Piecewise-linear transport-time CDF for each sample in transit.
  for i ∈ 𝒯
    if !isnothing(distributions)
      department = stat.samples[i].department
      distribution = distributions[getkey(distributions, department, "DEFAULT")]
      lb = minimum(distribution) / 60
      ub = maximum(distribution) / 60
      if lb == ub
        lb = max(0, lb - 1)
        ub += 1
      end
    else  # Baseline transport-time bounds when distributions are not specified.
      lb = 12
      ub = 22
    end

    # For sensitivity experiments, narrow the interval around the simulated realization.
    if narrow_mins >= 0
      true_transport_time = (stat.samples[i].time_arrived - stat.samples[i].time_requested)/60
      lb = max(lb, true_transport_time - narrow_mins)
      ub = min(ub, true_transport_time + narrow_mins)
    end
    
    lb = ordered_time[i] + lb * 60
    ub = ordered_time[i] + ub * 60
    far_future = current_time + 70 * 60

    if current_time ≥ ub
      ub = current_time + 60
    end

    if current_time < lb
      addPwlConstraint(model, sb_1, pr1[i],
        [ordered_time[i], lb - 1, ub, far_future],
        [0, 0, 1, 1]
      )
    else
      xpts = [current_time, min(current_time + 1, ub), ub, far_future]
      if lb < ub
        midpoint = (current_time + 1 - lb) / (ub - lb)
        ypts = [0, midpoint, 1, 1]
      else
        ypts = [0, 1, 1, 1]
      end
      addPwlConstraint(model, sb_1, pr1[i], xpts, ypts)
    end
  end

  if !hiearchical_opt
    @objective(model, Min,
      sum(T)
      + sum(pr1_objective .* expT1 .+ pr2_objective .* expT2)
      + soft_penalty * 60 * sum(deadline_slack)
      + soft_penalty * 60 * sum(deadline_slack_transit)
    )
  else
    # The small secondary term favors a later first-batch start.
    @objective(model, Min,
      sum(T)
      + sum(pr1_objective .* expT1 .+ pr2_objective .* expT2)
      + soft_penalty * 60 * sum(deadline_slack)
      + soft_penalty * 60 * sum(deadline_slack_transit)
      - 0.1 * (sb_1 - current_time)
    )
  end
  set_optimizer_attribute(model, "NonConvex", 2)
  set_attribute(model, "MIPGapAbs", 1)
  optimize!(model)

  status = termination_status(model)
  if status == MOI.TIME_LIMIT
    throw(OptimizationTimeoutError("Optimization timed out.", 10.0, status))
  end

  batch_time = round(Int, JuMP.value(sb_1))
  batch_contents = filter(x -> (JuMP.value(y1[x]) > 0.5), 𝒜) |> collect

  if length(batch_contents) == 0
    batch_time = current_time + 10
    return batch_time, batch_contents
  end
 

  return batch_time, batch_contents
end

function milp_algorithm(
  sim::Simulation, stat::SystemState, policy_state, 
  distributions, sample_duedate_sec::Int, narrow_mins::Int=-1, 
  hiearchical_opt::Bool=false, 
  soft_penalty::Float64=1.0, soft_deadline::Float64=55.0 * 60
)
  # Return while the centrifuge is running or no sample is available.
  if (state(stat.centrifuge_event) ∉ (ConcurrentSim.processed, ConcurrentSim.idle) ||
      isempty(stat.available ∪ stat.in_centrifuge))
    return ([stat.centrifuge_event], policy_state)
  end

  # Fill the centrifuge greedily.
  refill_centrifuge!(stat)

  # Identify vital samples that are available or still in transit.
  vitals_available = !isempty(filter(
    id -> stat.samples[id].priority == vital::SamplePriority,
    collect(stat.available ∪ stat.in_centrifuge)
  ))

  vitals_intransit = !isempty(filter(
    id -> stat.samples[id].priority == vital::SamplePriority,
    collect(stat.in_transit)
  ))

  # Solve the stochastic model when at least one vital sample is in the system.
  try
  if vitals_intransit || vitals_available
      (batch_time, batch_contents) = gsolve(stat, now(sim), [vital::SamplePriority], distributions, sample_duedate_sec,
        narrow_mins, hiearchical_opt, soft_penalty, soft_deadline)
      if batch_time ≤ now(sim)
        run_centrifuge!(sim, stat)
        return ([stat.centrifuge_event], policy_state)
      else
        events = [stat.centrifuge_event, timeout(sim, max(0, batch_time - now(sim)))]
        return (events, policy_state)
      end
    end
  catch e
    if e isa OptimizationTimeoutError
      @warn "MILP time limit reached; falling back to the look-ahead policy."
      return sota_vital_priority_with_timeout_algorithm(sim, stat, nothing)
    end
  end

  return sota_vital_priority_with_timeout_algorithm(sim, stat, nothing)
end

function milp_uj_algorithm(sim::Simulation, stat::SystemState, policy_state, distributions, sample_duedate_sec::Int,
  narrow_mins::Int=-1, hiearchical_opt::Bool=false, alpha_slope::Float64=1.0)
  # Return while the centrifuge is running or no sample is available.
  if (state(stat.centrifuge_event) ∉ (ConcurrentSim.processed, ConcurrentSim.idle) ||
      isempty(stat.available ∪ stat.in_centrifuge))
    return ([stat.centrifuge_event], policy_state)
  end

  # Fill the centrifuge greedily.
  refill_centrifuge!(stat)

  # Identify vital samples that are available or still in transit.
  vitals_available = !isempty(filter(
    id -> stat.samples[id].priority == vital::SamplePriority,
    collect(stat.available ∪ stat.in_centrifuge)
  ))

  vitals_intransit = !isempty(filter(
    id -> stat.samples[id].priority == vital::SamplePriority,
    collect(stat.in_transit)
  ))

  # Solve the tardy-sample model when at least one vital sample is in the system.
  if vitals_intransit || vitals_available
    (batch_time, batch_contents) = gsolve_tardy_minimization(stat, now(sim), [vital::SamplePriority], distributions, sample_duedate_sec,
      narrow_mins, hiearchical_opt, alpha_slope)
    if batch_time ≤ now(sim)
      run_centrifuge!(sim, stat)
      return ([stat.centrifuge_event], policy_state)
    else
      events = [stat.centrifuge_event, timeout(sim, max(0, batch_time - now(sim)))]
      return (events, policy_state)
    end
  end

  return sota_vital_priority_with_timeout_algorithm(sim, stat, nothing)
end
