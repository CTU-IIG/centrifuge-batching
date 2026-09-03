"""
FIFO with arrival-time tie-breaking. Run the centrifuge as frequently as
possible (fixed-schedule policy).
"""
function run_afap_algorithm(sim::Simulation, stat::SystemState, policy_state=nothing)
  # Only take actions if the centrifuge is not working
  if state(stat.centrifuge_event) ∉ (ConcurrentSim.processed, ConcurrentSim.idle)
    return ([stat.centrifuge_event], policy_state)
  end
  
  # The centrifuge completion event already wakes the policy.
  refill_centrifuge!(stat)
  run_centrifuge!(sim, stat)

  return ([stat.centrifuge_event], policy_state)
end

"""
FIFO with arrival-time tie-breaking. Start a batch two minutes after the first
vital sample is loaded, four minutes after the first other sample is loaded, or
immediately when the centrifuge is full (threshold-based policy).

A newly loaded vital sample replaces an existing non-vital timeout only when it
results in an earlier dispatch.
"""
function sota_algorithm(sim::Simulation, stat::SystemState, policy_state=nothing;
    vital_timeout=2*60, other_timeout=4*60)
  
  # Lazy creation of the policy state
  if isnothing(policy_state)
    policy_state = Dict{String, Union{Nothing, Bool, Real, AbstractEvent}}((
      "is_timeout_vital" => false,
      "timeout" => nothing,
      "timeout_registered_timestamp" => -1.0
    ))
  end

  # Handling events
  events = Vector{Union{ConcurrentSim.Event,ConcurrentSim.Timeout,Nothing}}()
  push!(events, stat.centrifuge_event, policy_state["timeout"])

  # Only take actions if the centrifuge is not working
  if state(stat.centrifuge_event) ∉ (ConcurrentSim.processed, ConcurrentSim.idle)
    return events, policy_state
  end

  # Load available samples and decide whether to register or replace a timeout.
  vitals_added = fill_centrifuge!(stat, vital::SamplePriority) > 0
  others_added = sum([fill_centrifuge!(stat, x) for x in [statim, routine]]) > 0
  if_add_timeout = false
  # Only add timeout if we add samples
  if vitals_added || others_added  
    # The first samples loaded into the centrifuge start a timeout.
    if isnothing(policy_state["timeout"])  
      if_add_timeout = true
    # A vital sample may replace a non-vital timeout.
    elseif !policy_state["is_timeout_vital"] && vitals_added
      if now(sim) + vital_timeout <
          policy_state["timeout_registered_timestamp"] + other_timeout
        if_add_timeout = true
      end
    end
  end

  if if_add_timeout
    event = timeout(sim, vitals_added ? vital_timeout : other_timeout)
    policy_state["timeout"] = event
    policy_state["timeout_registered_timestamp"] = now(sim)
    policy_state["is_timeout_vital"] = vitals_added
    push!(events, event)
  end

  # Dispatch only when at least one sample is loaded.
  if_run_centrifuge = false
  if !isempty(stat.in_centrifuge)
    # Dispatch immediately at capacity.
    if_run_centrifuge |= length(stat.in_centrifuge) == stat.centrifuge_capacity
    # Otherwise, dispatch when the active timeout expires.
    if_run_centrifuge |= (!isnothing(policy_state["timeout"]) &&
      state(policy_state["timeout"]) == ConcurrentSim.processed)
  end

  if if_run_centrifuge
    refill_centrifuge!(stat)
    run_centrifuge!(sim, stat)
    policy_state["timeout"] = nothing
    policy_state["timeout_registered_timestamp"] = -1.0
    policy_state["is_timeout_vital"] = false
  end

  return events, policy_state
end

"""
Priority FIFO that may postpone a batch when a vital sample is in transit
(look-ahead policy).
"""
function sota_vital_priority_with_timeout_algorithm(
    sim::Simulation,
    stat::SystemState,
    policy_state=nothing;
    vital_timeout=2*60, other_timeout=4*60, min_vital_transport=6*60,
    run_immediately_when_vitals_in_centrifuge=true, 
    postpone_for_vitals_in_consideration=true
  )
  # Lazy creation of the policy state
  if isnothing(policy_state)
    policy_state = Dict{String, Union{Nothing, Bool, Real, AbstractEvent}}((
      "is_timeout_vital" => false,
      "timeout" => nothing,
      "timeout_registered_timestamp" => -1.0
    ))
  end

  events = Vector{Union{ConcurrentSim.Event,ConcurrentSim.Timeout,Nothing}}()
  push!(events, stat.centrifuge_event, policy_state["timeout"])
  
  # Only take actions if the centrifuge is not working
  if state(stat.centrifuge_event) ∉ (ConcurrentSim.processed, ConcurrentSim.idle)
    return  (events, policy_state)
  end
  
  # Load available samples and decide whether to register or replace a timeout.
  vitals_added = (fill_centrifuge!(stat, vital::SamplePriority) > 0)
  others_added = (fill_centrifuge!(stat, statim::SamplePriority) > 0)
  others_added |= (fill_centrifuge!(stat, routine::SamplePriority) > 0)
  if_add_timeout = false
  # Only add timeout if we add samples
  if vitals_added || others_added  
    # The first samples loaded into the centrifuge start a timeout.
    if isnothing(policy_state["timeout"])  
      if_add_timeout = true
    # A vital sample may replace a non-vital timeout.
    elseif !policy_state["is_timeout_vital"] && vitals_added
      if now(sim) + vital_timeout <
          policy_state["timeout_registered_timestamp"] + other_timeout
        if_add_timeout = true
      end
    end
  end

  if if_add_timeout
    event = timeout(sim, vitals_added ? vital_timeout : other_timeout)
    policy_state["timeout"] = event
    policy_state["timeout_registered_timestamp"] = now(sim)
    policy_state["is_timeout_vital"] = vitals_added
    push!(events, event)
  end

  # Vital samples likely to arrive within the current centrifuge cycle.
  vitals_in_consideration = [sid for sid ∈ stat.in_transit
    if (stat.samples[sid].priority == vital::SamplePriority &&
        stat.samples[sid].time_requested + min_vital_transport < now(sim))
  ]

  # Vital samples already loaded in the centrifuge.
  vitals_in_centrifuge = [sid for sid ∈ stat.in_centrifuge 
    if stat.samples[sid].priority == vital::SamplePriority
  ]
    
  if_run_centrifuge = false
  # Dispatch only when at least one sample is loaded.
  if !isempty(stat.in_centrifuge)
    # A loaded vital sample may trigger immediate dispatch.
    if run_immediately_when_vitals_in_centrifuge
      if_run_centrifuge |= !isempty(vitals_in_centrifuge)
    end
    
    # A vital sample expected soon may postpone dispatch.
    if !postpone_for_vitals_in_consideration || isempty(vitals_in_consideration)
      # Dispatch a loaded vital sample.
      if_run_centrifuge |= !isempty(vitals_in_centrifuge)
      # Otherwise, dispatch immediately at capacity.
      if_run_centrifuge |= length(stat.in_centrifuge) == stat.centrifuge_capacity
      # Run when the active timeout expires.
      if_run_centrifuge |= (!isnothing(policy_state["timeout"]) &&
        state(policy_state["timeout"]) == ConcurrentSim.processed)
    end
    
    # Dispatch after the final in-system sample has been loaded.
    if_run_centrifuge |= isempty(stat.available) && isempty(stat.in_transit)
  end

  if if_run_centrifuge
    refill_centrifuge!(stat)
    run_centrifuge!(sim, stat)
    policy_state["timeout"] = nothing
    policy_state["timeout_registered_timestamp"] = -1.0
    policy_state["is_timeout_vital"] = false
  end

  return events, policy_state
end
