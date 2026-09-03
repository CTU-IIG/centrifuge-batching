using LabBatching

data = load_data(joinpath(pkgdir(LabBatching), "data"))

println("Loaded $(length(data.instances)) daily instances.")
println("Loaded $(length(data.vital_transport_bounds)) vital transport bounds.")
