# Third-party notices

See "Provenance and acknowledgements" in [README.md](README.md) for how this pipeline developed.

## mg_quant

The module layout, the rule naming scheme, some helper code, the rules for SingleM
(`workflow/rules/read_annotate/singlem.smk`) and, in part, the rules for fastp
(`workflow/rules/preprocess/fastp.smk`) and Kraken2
(`workflow/rules/read_annotate/kraken2.smk`) are shared with `mg_quant`
(https://github.com/3d-omics/mg_quant), whose main authors according to its commit history are Jorge
Langa and Antton Alberdi. Its licence notice is reproduced here as published:

```
MIT License

Copyright (c) 2021, AUTHORS

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## MAGScoT

`workflow/scripts/MAGScoT/` contains a copy of MAGScoT (https://github.com/ikmb/MAGScoT), licensed
under the GNU General Public License v3. Our `MAGScoT.R` differs from the upstream file in
whitespace and, since 2026-12-30, in one place that is marked in the file: the merging of bins ends when no bins overlap,
where the original stops with an error. The licence text is in
[`workflow/scripts/MAGScoT/LICENSE`](workflow/scripts/MAGScoT/LICENSE).
