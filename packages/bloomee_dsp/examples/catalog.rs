fn main() {
    for id in bloomee_dsp::catalog_ids() {
        println!("{id}");
        for (label, default) in bloomee_dsp::catalog_parameters(id).unwrap() {
            println!("\t{default:.7}\t{}", label.replace(['\t', '\r', '\n'], " "));
        }
    }
}
