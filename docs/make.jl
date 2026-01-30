using FeatherscopeExtraction
using Documenter

DocMeta.setdocmeta!(FeatherscopeExtraction, :DocTestSetup, :(using FeatherscopeExtraction); recursive=true)

makedocs(;
    modules=[FeatherscopeExtraction],
    authors="Galen Lynch <galen@galenlynch.com>",
    sitename="FeatherscopeExtraction.jl",
    format=Documenter.HTML(;
        canonical="https://galenlynch.github.io/FeatherscopeExtraction.jl",
        edit_link="main",
        assets=String[],
    ),
    pages=[
        "Home" => "index.md",
    ],
)

deploydocs(;
    repo="github.com/galenlynch/FeatherscopeExtraction.jl",
    devbranch="main",
)
