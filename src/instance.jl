struct DailySamples
    samples::Vector{Sample}
    day::Date
    id::Int64
end

mutable struct Instance
    samples::DailySamples
    centrifuge_capacity::Int
    centrifuging_time::Int

    Instance(samples::DailySamples, centrifuge_capacity::Int, centrifuging_time::Int) = new(samples, centrifuge_capacity, centrifuging_time)
    Instance(samples::DailySamples) = new(samples,  56, 15*60)
end
