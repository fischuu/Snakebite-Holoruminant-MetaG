include: "__functions__.smk"
include: "bakta.smk"
include: "camper.smk"
include: "quast.smk"
include: "gtdbtk.smk"
include: "dram.smk"
include: "dram_mag.smk"
include: "eggnog.smk"
include: "checkm2.smk"
include: "proteinortho.smk"
include: "phylophlan.smk"
include: "summary.smk"


rule mag_annotate:
    """Annotate the dereplicated MAG catalogue with every configured tool"""
    input:
        rules.mag_annotate__bakta__run.output,
        rules.mag_annotate__bakta_mags.input,
        rules.mag_annotate__camper.input,
        rules.mag_annotate__eggnog__run.output,
        rules.mag_annotate__quast__run.output,
        rules.mag_annotate__checkm2__predict.output,
        rules.mag_annotate__gtdbtk__classify.output,
        rules.mag_annotate__dram.input,
        rules.mag_annotate__dram_mags.input,
        rules.mag_annotate__proteinortho__run.output,
        rules.mag_annotate__phylophlan__run.output,
        rules.mag_annotate__summary.input,
        PIPELINE_REPORT / "mag_annotate.pdf",
