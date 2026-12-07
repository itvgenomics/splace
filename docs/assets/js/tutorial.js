// The tutorials: one per scenario of SPLACE v4, each step with an animation
// recorded in the app (assets/gif, from GUI/test/tutorial_*_shots_test.dart
// and paper/figuras/tutorial_gifs.py) and a text in English, Portuguese and
// Spanish. Progress is kept in this browser.
(function () {
  const RELEASES = 'https://github.com/itvgenomics/splace/releases/latest';
  const DONE_KEY = 'splace-tutorial-done-v2';
  const T = (en, pt, es) => ({ en, pt, es });
  const tr = (o, lang) => (o == null ? '' : typeof o === 'string' ? o : (o[lang] ?? o.en));

  const UI = {
    what: T('What SPLACE does', 'O que o SPLACE faz', 'Qué hace SPLACE'),
    do: T('Do this', 'Faça assim', 'Haga esto'),
    see: T('What you should see', 'O que você deve ver', 'Qué debería ver'),
    done: T('Done', 'Feito', 'Hecho'),
    data: T('Files', 'Arquivos', 'Archivos'),
    replay: T('Replay', 'Repetir', 'Repetir'),
    zoom: T('Click the animation to enlarge it.', 'Clique na animação para ampliá-la.', 'Haga clic en la animación para ampliarla.'),
    steps: T('steps', 'etapas', 'pasos'),
    app: T('SPLACE v4 for Windows, Linux or macOS', 'SPLACE v4 para Windows, Linux ou macOS', 'SPLACE v4 para Windows, Linux o macOS'),
    appSub: T('nothing else to install', 'nada mais para instalar', 'nada más que instalar'),
  };

  const SCENARIOS = [
    // ------------------------------------------------------------ 1. genomes
    {
      id: 'genomes',
      title: T('Organelle genomes by taxon', 'Genomas organelares por táxon', 'Genomas organelares por taxón'),
      sub: T('13 mitogenomes of Trachinotus', '13 mitogenomas de Trachinotus', '13 mitogenomas de Trachinotus'),
      intro: T(
        `<p>You will search NCBI for the complete mitochondrial genomes of the pompanos (<i>Trachinotus</i>, Carangidae), the genus of <a href="https://doi.org/10.3390/d18020088">Balcázar et al. (2026)</a>, check their identity, align the 13 protein-coding genes by codons, test saturation by codon position and infer the tree. Everything comes from the internet: no file to download.</p>
         <p>When this tutorial was recorded (30 November 2026) NCBI had 13 complete mitogenomes of 7 species. New genomes may appear in your search; to repeat the run exactly, paste the 13 accessions in option 1b instead.</p>`,
        `<p>Você vai buscar no NCBI os genomas mitocondriais completos dos pampos (<i>Trachinotus</i>, Carangidae), o gênero de <a href="https://doi.org/10.3390/d18020088">Balcázar et al. (2026)</a>, conferir a identidade deles, alinhar por códons os 13 genes codificadores de proteína, testar a saturação por posição do códon e inferir a árvore. Tudo vem da internet: não há arquivo para baixar.</p>
         <p>Quando este tutorial foi gravado (30 de novembro de 2026), o NCBI tinha 13 mitogenomas completos de 7 espécies. Genomas novos podem aparecer na sua busca; para repetir exatamente a execução, cole os 13 acessos na opção 1b.</p>`,
        `<p>Buscará en NCBI los genomas mitocondriales completos de los pámpanos (<i>Trachinotus</i>, Carangidae), el género de <a href="https://doi.org/10.3390/d18020088">Balcázar et al. (2026)</a>, comprobará su identidad, alineará por codones los 13 genes codificantes de proteínas, probará la saturación por posición del codón e inferirá el árbol. Todo viene de internet: no hay archivo que descargar.</p>
         <p>Cuando se grabó este tutorial (30 de noviembre de 2026), NCBI tenía 13 mitogenomas completos de 7 especies. Pueden aparecer genomas nuevos en su búsqueda; para repetir exactamente la ejecución, pegue las 13 accesiones en la opción 1b.</p>`),
      files: [
        ['data/trachinotus_mitogenomes_accessions.txt', T('The 13 accessions of the recorded run', 'Os 13 acessos da execução gravada', 'Las 13 accesiones de la ejecución grabada')],
        ['data/trachinotus_mitogenomes.splc', T('The finished project (open it in SPLACE)', 'O projeto pronto (abra no SPLACE)', 'El proyecto terminado (ábralo en SPLACE)')],
      ],
      steps: [
        {
          id: 'search', gif: 'genomes_search', where: T('Step 1 · Load Data', 'Etapa 1 · Carregar Dados', 'Paso 1 · Cargar datos'),
          title: T('Search NCBI by taxon', 'Buscar no NCBI por táxon', 'Buscar en NCBI por taxón'),
          what: T('SPLACE builds the Entrez query from the name, the genome type and the scope (shown under “Query preview”), lists what NCBI has and lets you review it before anything is downloaded. After the import, SynGenes reads every gene name; where the /gene and /product of a record name different genes, it asks which one is right, comparing the sequence with the same gene in the other genomes.',
            'O SPLACE monta a consulta ao Entrez a partir do nome, do tipo de genoma e do escopo (mostrada em “Prévia da query”), lista o que o NCBI tem e deixa você revisar antes de baixar qualquer coisa. Depois da importação, o SynGenes lê cada nome de gene; quando o /gene e o /product de um registro indicam genes diferentes, ele pergunta qual está certo, comparando a sequência com o mesmo gene nos outros genomas.',
            'SPLACE construye la consulta de Entrez a partir del nombre, el tipo de genoma y el alcance (mostrada en “Vista previa de la query”), lista lo que tiene NCBI y le permite revisarlo antes de descargar nada. Tras la importación, SynGenes lee cada nombre de gen; cuando el /gene y el /product de un registro nombran genes distintos, pregunta cuál es el correcto, comparando la secuencia con el mismo gen en los otros genomas.'),
          do: T(['In option 1a, keep <b>Genomes</b> and type <code>Trachinotus</code> in <b>Taxonomic name</b>.', 'Turn on <b>Complete only</b> and click <b>Search</b>.', 'In the review, keep the 13 genomes and click <b>Import 13</b>.', 'In <b>Review gene names</b>, the four records whose /gene says “rrn16” but whose sequence is the 16S keep the /product name: click <b>Apply Corrections</b>.', 'In option 1b, <b>Paste accession numbers</b>, type <code>PX528615.1 NC_057648.1 NC_082556.1 NC_023954.1</code> (the mitogenome of <i>T. mookalee</i>, not titled “complete genome” in GenBank, and the outgroups <i>Caranx crysos</i>, <i>C. latus</i> and <i>Selar crumenophthalmus</i>) and click <b>Fetch</b>.'],
            ['Na opção 1a, mantenha <b>Genomas</b> e digite <code>Trachinotus</code> em <b>Nome taxonômico</b>.', 'Ligue <b>Apenas completos</b> e clique em <b>Buscar</b>.', 'Na revisão, mantenha os 13 genomas e clique em <b>Importar 13</b>.', 'Em <b>Revisão dos nomes dos genes</b>, os quatro registros cujo /gene diz “rrn16” mas cuja sequência é o 16S ficam com o nome do /product: clique em <b>Aplicar Correções</b>.', 'Na opção 1b, <b>Colar números de acesso</b>, digite <code>PX528615.1 NC_057648.1 NC_082556.1 NC_023954.1</code> (o mitogenoma de <i>T. mookalee</i>, que não tem “complete genome” no título no GenBank, e os grupos externos <i>Caranx crysos</i>, <i>C. latus</i> e <i>Selar crumenophthalmus</i>) e clique em <b>Buscar</b>.'],
            ['En la opción 1a, mantenga <b>Genomas</b> y escriba <code>Trachinotus</code> en <b>Nombre taxonómico</b>.', 'Active <b>Solo completos</b> y haga clic en <b>Buscar</b>.', 'En la revisión, mantenga los 13 genomas y haga clic en <b>Importar 13</b>.', 'En <b>Revisión de los nombres de genes</b>, los cuatro registros cuyo /gene dice “rrn16” pero cuya secuencia es el 16S se quedan con el nombre del /product: haga clic en <b>Aplicar Correcciones</b>.', 'En la opción 1b, <b>Pegar números de acceso</b>, escriba <code>PX528615.1 NC_057648.1 NC_082556.1 NC_023954.1</code> (el mitogenoma de <i>T. mookalee</i>, que no lleva “complete genome” en el título en GenBank, y los grupos externos <i>Caranx crysos</i>, <i>C. latus</i> y <i>Selar crumenophthalmus</i>) y haga clic en <b>Buscar</b>.']),
          see: T('Step 2 lists 17 records: 14 <i>Trachinotus</i> of 7 species (<i>T. ovatus</i> 4, <i>T. goodei</i> 3, <i>T. carolinus</i> 2, <i>T. blochii</i> 2, <i>T. falcatus</i>, <i>T. baillonii</i>, <i>T. mookalee</i>) and the three outgroups.',
            'A etapa 2 lista 17 registros: 14 <i>Trachinotus</i> de 7 espécies (<i>T. ovatus</i> 4, <i>T. goodei</i> 3, <i>T. carolinus</i> 2, <i>T. blochii</i> 2, <i>T. falcatus</i>, <i>T. baillonii</i>, <i>T. mookalee</i>) e os três grupos externos.',
            'El paso 2 lista 17 registros: 14 <i>Trachinotus</i> de 7 especies (<i>T. ovatus</i> 4, <i>T. goodei</i> 3, <i>T. carolinus</i> 2, <i>T. blochii</i> 2, <i>T. falcatus</i>, <i>T. baillonii</i>, <i>T. mookalee</i>) y los tres grupos externos.'),
          tip: T('An NCBI API key (key button in the top bar) makes the NCBI requests faster.', 'Uma chave de API do NCBI (botão da chave na barra superior) deixa as requisições ao NCBI mais rápidas.', 'Una clave de API de NCBI (botón de la llave en la barra superior) acelera las solicitudes a NCBI.'),
        },
        {
          id: 'verify', gif: 'genomes_verify', where: T('Step 2 · Loaded Records', 'Etapa 2 · Registros Carregados', 'Paso 2 · Registros cargados'),
          title: T('Check the identity of the records', 'Conferir a identidade dos registros', 'Comprobar la identidad de los registros'),
          what: T('The COI of every genome goes to GenBank BLAST and to the BOLD ID Engine. The names of the record and of the best matches are checked against GBIF, so a match filed under a synonym counts for the accepted species. A genome whose best matches belong to another species is flagged as a possible misidentification. The databases change, so every run queries them again. Then the taxonomy of the records comes from GBIF through dataFishing (2b): the steps after step 2 wait for it.',
            'O COI de cada genoma vai para o BLAST do GenBank e para o BOLD ID Engine. Os nomes do registro e dos melhores resultados são conferidos no GBIF, de modo que um resultado arquivado sob um sinônimo conta para a espécie aceita. Um genoma cujos melhores resultados são de outra espécie é sinalizado como possível erro de identificação. Os bancos mudam, então cada execução os consulta de novo. Depois, a taxonomia dos registros vem do GBIF pelo dataFishing (2b): as etapas depois da 2 esperam por ela.',
            'El COI de cada genoma va a BLAST de GenBank y al BOLD ID Engine. Los nombres del registro y de los mejores resultados se comprueban en GBIF, de modo que un resultado archivado bajo un sinónimo cuenta para la especie aceptada. Un genoma cuyos mejores resultados son de otra especie se marca como posible error de identificación. Las bases cambian, así que cada ejecución las consulta de nuevo. Después, la taxonomía de los registros viene de GBIF mediante dataFishing (2b): los pasos tras el 2 la esperan.'),
          do: T(['Click <b>Identify species (GenBank + BOLD)</b>.', 'COI is already selected (BOLD identifies COI); keep <b>Same species from (%)</b> at 98 and click <b>Identify</b>.', 'Read the results and close the list (<b>Cancel</b>: there is nothing to change).', 'In 2b, keep <b>GBIF</b> and click <b>Fetch taxonomy (GBIF)</b>.'],
            ['Clique em <b>Identificar espécies (GenBank + BOLD)</b>.', 'O COI já vem selecionado (o BOLD identifica o COI); mantenha <b>Mesma espécie a partir de (%)</b> em 98 e clique em <b>Identificar</b>.', 'Leia os resultados e feche a lista (<b>Cancelar</b>: não há nada a mudar).', 'Em 2b, mantenha <b>GBIF</b> e clique em <b>Buscar taxonomia (GBIF)</b>.'],
            ['Haga clic en <b>Identificar especies (GenBank + BOLD)</b>.', 'El COI ya viene seleccionado (BOLD identifica el COI); mantenga <b>Misma especie desde (%)</b> en 98 y haga clic en <b>Identificar</b>.', 'Lea los resultados y cierre la lista (<b>Cancelar</b>: no hay nada que cambiar).', 'En 2b, mantenga <b>GBIF</b> y haga clic en <b>Obtener taxonomía (GBIF)</b>.']),
          see: T('0 of 17 genomes flagged. <i>T. mookalee</i> and <i>Caranx latus</i> have no other sequence of their own species: their closest matches (<i>T. blochii</i>, 99.85 %; <i>C. hippos</i>, 100 %) do not contest the names. Taxonomy: 10 of 10 species found in GBIF.', '0 de 17 genomas sinalizados. <i>T. mookalee</i> e <i>Caranx latus</i> não têm outra sequência da própria espécie: os resultados mais próximos (<i>T. blochii</i>, 99,85 %; <i>C. hippos</i>, 100 %) não contestam os nomes. Taxonomia: 10 de 10 espécies encontradas no GBIF.', '0 de 17 genomas marcados. <i>T. mookalee</i> y <i>Caranx latus</i> no tienen otra secuencia de su propia especie: los resultados más cercanos (<i>T. blochii</i>, 99,85 %; <i>C. hippos</i>, 100 %) no cuestionan los nombres. Taxonomía: 10 de 10 especies encontradas en GBIF.'),
        },
        {
          id: 'markers', gif: 'genomes_markers', where: T('Step 3 · Features and Markers', 'Etapa 3 · Anotações e Marcadores', 'Paso 3 · Anotaciones y Marcadores'),
          title: T('Choose the markers', 'Escolher os marcadores', 'Elegir los marcadores'),
          what: T('SPLACE lists every gene of the records under its SynGenes name, with maps of presence and length per sample, so missing or truncated genes show up before the alignment.',
            'O SPLACE lista cada gene dos registros pelo nome do SynGenes, com mapas de presença e de comprimento por amostra, de modo que genes ausentes ou truncados aparecem antes do alinhamento.',
            'SPLACE lista cada gen de los registros con su nombre de SynGenes, con mapas de presencia y de longitud por muestra, de modo que los genes ausentes o truncados aparecen antes del alineamiento.'),
          do: T(['Keep the annotation type <b>CDS</b> and the 13 protein-coding genes selected (ATP6 to ND6).'], ['Mantenha o tipo de anotação <b>CDS</b> e os 13 genes codificadores selecionados (ATP6 a ND6).'], ['Mantenga el tipo de anotación <b>CDS</b> y los 13 genes codificantes seleccionados (ATP6 a ND6).']),
          see: T('13 markers selected, each present in the 17 genomes.', '13 marcadores selecionados, cada um presente nos 17 genomas.', '13 marcadores seleccionados, cada uno presente en los 17 genomas.'),
        },
        {
          id: 'align', gif: 'genomes_align', where: T('Step 4 · Sequence Alignment', 'Etapa 4 · Alinhamento de Sequências', 'Paso 4 · Alineamiento de secuencias'),
          title: T('Align by codons and trim', 'Alinhar por códons e cortar', 'Alinear por codones y recortar'),
          what: T('In codon-aware mode, each CDS is read in the frame of its /codon_start, translated with its /transl_table (code 2 here), aligned as protein by MAFFT and turned back into a codon alignment, checked codon by codon. trimAl then removes poorly aligned regions from the protein alignment and back-translates it (-backtrans), so only whole codons are removed and the reading frame is kept for the partitions and the saturation test.',
            'No modo por códons, cada CDS é lido no quadro do seu /codon_start, traduzido com a sua /transl_table (aqui, o código 2), alinhado como proteína pelo MAFFT e convertido de volta em alinhamento de códons, conferido códon a códon. Depois o trimAl remove as regiões mal alinhadas do alinhamento de proteínas e o retrotraduz (-backtrans), de modo que só códons inteiros saem e o quadro de leitura é mantido para as partições e o teste de saturação.',
            'En el modo por codones, cada CDS se lee en el marco de su /codon_start, se traduce con su /transl_table (aquí, el código 2), se alinea como proteína con MAFFT y se convierte de nuevo en alineamiento de codones, comprobado codón a codón. Luego trimAl elimina las regiones mal alineadas del alineamiento de proteínas y lo retrotraduce (-backtrans), de modo que solo se eliminan codones enteros y se mantiene el marco de lectura para las particiones y la prueba de saturación.'),
          do: T(['In <b>Sequence Type</b>, choose <b>Codon-aware</b>.', 'Click <b>Run MAFFT Alignment (Codon-aware)</b>.', 'When SPLACE asks whether to trim, click <b>Yes, set up trimming</b>, then <b>Trim with trimAl -backtrans</b>.'],
            ['Em <b>Tipo de sequência</b>, escolha <b>Codon-aware</b>.', 'Clique em <b>Executar Alinhamento MAFFT (Codon-aware)</b>.', 'Quando o SPLACE perguntar se deve cortar, clique em <b>Sim, configurar trimagem</b> e depois em <b>Cortar com trimAl -backtrans</b>.'],
            ['En <b>Tipo de secuencia</b>, elija <b>Codon-aware</b>.', 'Haga clic en <b>Ejecutar alineamiento MAFFT (Codon-aware)</b>.', 'Cuando SPLACE pregunte si recortar, haga clic en <b>Sí, configurar el recorte</b> y luego en <b>Recortar con trimAl -backtrans</b>.']),
          see: T('13 alignments of 17 sequences, from ATP8 (165 bp) to ND5 (1,836 bp). Three lose whole codons: ATP6 (681 → 675 bp), ATP8 (165 → 162 bp) and ND6 (519 → 507 bp).',
            '13 alinhamentos de 17 sequências, do ATP8 (165 pb) ao ND5 (1.836 pb). Três perdem códons inteiros: ATP6 (681 → 675 pb), ATP8 (165 → 162 pb) e ND6 (519 → 507 pb).',
            '13 alineamientos de 17 secuencias, del ATP8 (165 pb) al ND5 (1.836 pb). Tres pierden codones enteros: ATP6 (681 → 675 pb), ATP8 (165 → 162 pb) y ND6 (519 → 507 pb).'),
        },
        {
          id: 'saturation', gif: 'genomes_saturation', where: T('Step 5 · Saturation Test', 'Etapa 5 · Teste de Saturação', 'Paso 5 · Prueba de saturación'),
          title: T('Test saturation by codon position', 'Testar a saturação por posição do códon', 'Probar la saturación por posición del codón'),
          what: T('IQ-TREE 3 infers the tree of each gene; PhyKIT regresses the uncorrected p-distances between pairs of taxa on their distance in that tree, for the 1st, 2nd and 3rd codon positions, 1st+2nd and all sites. A slope near 1 means no saturation; near 0, saturation. The results become one recommendation for the partitions of step 6.',
            'O IQ-TREE 3 infere a árvore de cada gene; o PhyKIT regride as distâncias p não corrigidas entre pares de táxons sobre a distância deles nessa árvore, para a 1ª, a 2ª e a 3ª posições do códon, 1ª+2ª e todos os sítios. Inclinação perto de 1 indica ausência de saturação; perto de 0, saturação. Os resultados viram uma recomendação para as partições da etapa 6.',
            'IQ-TREE 3 infiere el árbol de cada gen; PhyKIT hace la regresión de las distancias p no corregidas entre pares de taxones sobre su distancia en ese árbol, para la 1.ª, 2.ª y 3.ª posiciones del codón, 1.ª+2.ª y todos los sitios. Una pendiente cerca de 1 indica ausencia de saturación; cerca de 0, saturación. Los resultados se convierten en una recomendación para las particiones del paso 6.'),
          do: T(['Click <b>Run saturation test</b> and read the heat map (one row per gene, one column per codon position).', 'Under the suggestion, click <b>Mark “Exclude position 3” in step 6b</b>.'], ['Clique em <b>Executar teste de saturação</b> e leia o mapa de calor (uma linha por gene, uma coluna por posição do códon).', 'Abaixo da sugestão, clique em <b>Marcar “Excluir posição 3” na etapa 6b</b>.'], ['Haga clic en <b>Ejecutar prueba de saturación</b> y lea el mapa de calor (una fila por gen, una columna por posición del codón).', 'Bajo la sugerencia, haga clic en <b>Marcar “Excluir posición 3” en el paso 6b</b>.']),
          see: T('The 3rd position is saturated in all 13 genes (slopes 0.10 to 0.28); the 1st is saturated in 5 (ND1, ND2, ND4, ND4L, ND6) and the 2nd in none. The recommendation: remove the 3rd position and keep the other two, partitioned by codon position.',
            'A 3ª posição está saturada nos 13 genes (inclinações de 0,10 a 0,28); a 1ª, em 5 (ND1, ND2, ND4, ND4L, ND6), e a 2ª, em nenhum. A recomendação: remover a 3ª posição e manter as outras duas, particionadas por posição do códon.',
            'La 3.ª posición está saturada en los 13 genes (pendientes de 0,10 a 0,28); la 1.ª, en 5 (ND1, ND2, ND4, ND4L, ND6), y la 2.ª, en ninguno. La recomendación: eliminar la 3.ª posición y mantener las otras dos, particionadas por posición del codón.'),
        },
        {
          id: 'matrix', gif: 'genomes_matrix', where: T('Step 6 · Concatenate and NEXUS', 'Etapa 6 · Concatenar e NEXUS', 'Paso 6 · Concatenar y NEXUS'),
          title: T('Build the supermatrix', 'Montar a supermatriz', 'Construir la supermatriz'),
          what: T('The p-distances between the taxa are joined by UPGMA, and the smaller of the two groups joined last is suggested as the outgroup. The supermatrix is written in NEXUS, PHYLIP and FASTA, with partitions by gene and codon position.',
            'As distâncias p entre os táxons são agrupadas por UPGMA, e o menor dos dois grupos unidos por último é sugerido como grupo externo. A supermatriz é gravada em NEXUS, PHYLIP e FASTA, com partições por gene e posição do códon.',
            'Las distancias p entre los taxones se agrupan por UPGMA, y el menor de los dos grupos unidos al final se sugiere como grupo externo. La supermatriz se escribe en NEXUS, PHYLIP y FASTA, con particiones por gen y posición del codón.'),
          do: T(['Under <b>Suggested outgroup</b>, click <b>Use as outgroup</b>.', 'Click <b>Build supermatrix</b>.'], ['Em <b>Grupo externo sugerido</b>, clique em <b>Usar como grupo externo</b>.', 'Clique em <b>Gerar supermatriz</b>.'], ['En <b>Grupo externo sugerido</b>, haga clic en <b>Usar como grupo externo</b>.', 'Haga clic en <b>Generar supermatriz</b>.']),
          see: T('Suggested outgroup: <i>Caranx crysos</i>, <i>C. latus</i> and <i>Selar crumenophthalmus</i> (mean p-distance 0.214 to the ingroup). Supermatrix of 17 taxa × 7,586 sites, 26 partitions (13 genes × 1st and 2nd positions), no missing data.',
            'Grupo externo sugerido: <i>Caranx crysos</i>, <i>C. latus</i> e <i>Selar crumenophthalmus</i> (distância p média de 0,214 ao grupo interno). Supermatriz de 17 táxons × 7.586 sítios, 26 partições (13 genes × 1ª e 2ª posições), sem dados ausentes.',
            'Grupo externo sugerido: <i>Caranx crysos</i>, <i>C. latus</i> y <i>Selar crumenophthalmus</i> (distancia p media de 0,214 al grupo interno). Supermatriz de 17 taxones × 7.586 sitios, 26 particiones (13 genes × 1.ª y 2.ª posiciones), sin datos faltantes.'),
        },
        {
          id: 'tree', gif: 'genomes_tree', where: T('Step 7 · Phylogenetic Inference', 'Etapa 7 · Inferência Filogenética', 'Paso 7 · Inferencia filogenética'),
          title: T('Infer the tree', 'Inferir a árvore', 'Inferir el árbol'),
          what: T('IQ-TREE 3 selects the model of each partition with ModelFinder, merges partitions that share a model and computes UFBoot and SH-aLRT support. The random seed is fixed (12345) and kept in the project, so the run can be repeated.',
            'O IQ-TREE 3 escolhe o modelo de cada partição com o ModelFinder, funde as partições que compartilham modelo e calcula o suporte por UFBoot e SH-aLRT. A semente aleatória é fixa (12345) e fica no projeto, de modo que a execução pode ser repetida.',
            'IQ-TREE 3 elige el modelo de cada partición con ModelFinder, fusiona las particiones que comparten modelo y calcula el soporte por UFBoot y SH-aLRT. La semilla aleatoria es fija (12345) y queda en el proyecto, de modo que la ejecución puede repetirse.'),
          do: T(['Check the command in <b>Command preview</b> and click <b>Run IQ-TREE3</b>.'], ['Confira o comando em <b>Prévia do comando</b> e clique em <b>Executar IQ-TREE3</b>.'], ['Revise el comando en <b>Vista previa del comando</b> y haga clic en <b>Ejecutar IQ-TREE3</b>.']),
          see: T('A run under <b>Runs</b>, log-likelihood −16,374.57. IQ-TREE gives exactly the same tree for the same seed only with one thread (set Threads to 1).',
            'Uma execução em <b>Execuções</b>, log-verossimilhança −16.374,57. O IQ-TREE dá exatamente a mesma árvore para a mesma semente só com um thread (ajuste Threads para 1).',
            'Una ejecución en <b>Ejecuciones</b>, log-verosimilitud −16.374,57. IQ-TREE da exactamente el mismo árbol para la misma semilla solo con un hilo (ponga Threads en 1).'),
        },
        {
          id: 'figure', gif: 'genomes_figure', where: T('Step 8 · Tree Viewer', 'Etapa 8 · Visualizar Árvore', 'Paso 8 · Visualizar Árbol'),
          title: T('Edit the figure and copy the methods', 'Editar a figura e copiar os métodos', 'Editar la figura y copiar los métodos'),
          what: T('The editor works at print size (cm and pt) and exports SVG and PNG at 300 dpi. Below the tree, SPLACE writes the methods paragraph from what was run (programs, versions, parameters, models, support and seeds) with the references, in the language of the app.',
            'O editor trabalha no tamanho de impressão (cm e pt) e exporta SVG e PNG a 300 dpi. Abaixo da árvore, o SPLACE redige o parágrafo de métodos a partir do que foi executado (programas, versões, parâmetros, modelos, suporte e sementes), com as referências, no idioma do aplicativo.',
            'El editor trabaja a tamaño de impresión (cm y pt) y exporta SVG y PNG a 300 ppp. Debajo del árbol, SPLACE redacta el párrafo de métodos a partir de lo ejecutado (programas, versiones, parámetros, modelos, soporte y semillas), con las referencias, en el idioma de la aplicación.'),
          do: T(['Click <b>Open the tree editor</b>, then <b>Whole figure</b>; close it with <b>Done</b>.', 'Scroll to <b>Methods text</b> and click <b>Copy text and references</b>.', 'Save the project (disk icon in the top bar): one .splc file with the whole analysis.'],
            ['Clique em <b>Abrir o editor da árvore</b> e depois em <b>Figura inteira</b>; feche com <b>Concluir</b>.', 'Role até <b>Texto de métodos</b> e clique em <b>Copiar texto e referências</b>.', 'Salve o projeto (ícone do disquete na barra superior): um único arquivo .splc com a análise inteira.'],
            ['Haga clic en <b>Abrir el editor del árbol</b> y luego en <b>Figura completa</b>; ciérrelo con <b>Listo</b>.', 'Desplácese hasta <b>Texto de métodos</b> y haga clic en <b>Copiar texto y referencias</b>.', 'Guarde el proyecto (icono del disquete en la barra superior): un único archivo .splc con todo el análisis.']),
          see: T('The tree rooted on <i>T. baillonii</i>, each species in its own clade, and a methods paragraph that cites MAFFT, trimAl, PhyKIT, IQ-TREE 3, ModelFinder and UFBoot.',
            'A árvore enraizada em <i>T. baillonii</i>, cada espécie em seu clado, e um parágrafo de métodos que cita MAFFT, trimAl, PhyKIT, IQ-TREE 3, ModelFinder e UFBoot.',
            'El árbol enraizado en <i>T. baillonii</i>, cada especie en su clado, y un párrafo de métodos que cita MAFFT, trimAl, PhyKIT, IQ-TREE 3, ModelFinder y UFBoot.'),
        },
      ],
    },
    // ------------------------------------------------------------ 2. markers
    {
      id: 'markers',
      title: T('Individual markers', 'Marcadores individuais', 'Marcadores individuales'),
      sub: T('COI, CYTB and 16S of Selene', 'COI, CYTB e 16S de Selene', 'COI, CYTB y 16S de Selene'),
      intro: T(
        `<p>When a group has few genomes, SPLACE searches individual markers. You will search COI, CYTB and 16S of the moonfishes (<i>Selene</i>, Carangidae) in GenBank and BOLD, with every name of each gene in SynGenes, join the records of the same specimen and build a tree with one specimen per species.</p>
         <p>The search found 201 records on 30 November 2026; yours may find more.</p>`,
        `<p>Quando um grupo tem poucos genomas, o SPLACE busca marcadores individuais. Você vai buscar COI, CYTB e 16S dos peixes-galo (<i>Selene</i>, Carangidae) no GenBank e no BOLD, com todos os nomes de cada gene no SynGenes, reunir os registros do mesmo espécime e construir uma árvore com um espécime por espécie.</p>
         <p>A busca encontrou 201 registros em 30 de novembro de 2026; a sua pode encontrar mais.</p>`,
        `<p>Cuando un grupo tiene pocos genomas, SPLACE busca marcadores individuales. Buscará COI, CYTB y 16S de los jureles de penacho (<i>Selene</i>, Carangidae) en GenBank y BOLD, con todos los nombres de cada gen en SynGenes, unirá los registros del mismo espécimen y construirá un árbol con un espécimen por especie.</p>
         <p>La búsqueda encontró 201 registros el 30 de noviembre de 2026; la suya puede encontrar más.</p>`),
      files: [['data/selene_markers.splc', T('The finished project (open it in SPLACE)', 'O projeto pronto (abra no SPLACE)', 'El proyecto terminado (ábralo en SPLACE)')]],
      steps: [
        {
          id: 'search', gif: 'markers_search', where: T('Step 1 · Load Data', 'Etapa 1 · Carregar Dados', 'Paso 1 · Cargar datos'),
          title: T('Search the markers in GenBank and BOLD', 'Buscar os marcadores no GenBank e no BOLD', 'Buscar los marcadores en GenBank y BOLD'),
          what: T('One Entrez query per marker, built from all its SynGenes names (COI, COX1, CO1…), plus the public records of BOLD for COI. A record in both databases is imported once, from GenBank. In the review, records are grouped by specimen through their /specimen_voucher, /isolate or /haplotype.',
            'Uma consulta ao Entrez por marcador, montada com todos os nomes do SynGenes (COI, COX1, CO1…), e os registros públicos do BOLD para o COI. Um registro presente nos dois bancos é importado uma vez, do GenBank. Na revisão, os registros são agrupados por espécime pelo /specimen_voucher, /isolate ou /haplotype.',
            'Una consulta de Entrez por marcador, construida con todos sus nombres de SynGenes (COI, COX1, CO1…), más los registros públicos de BOLD para el COI. Un registro presente en las dos bases se importa una vez, desde GenBank. En la revisión, los registros se agrupan por espécimen mediante /specimen_voucher, /isolate o /haplotype.'),
          do: T(['In option 1a, click <b>Individual markers</b> and type <code>Selene</code>.', 'The markers start as COI, 12S and CYTB: click <b>12S</b> to remove it and <b>16S</b> to add it. Keep <b>Also search BOLD Systems</b> on.', 'Click <b>Search</b>.', 'In the review, open <b>Select</b> and choose <b>One specimen per species</b>, then click <b>Import</b>.', 'In <b>Link markers by specimen</b>, check the suggested links and click <b>Use one row per specimen</b>.'],
            ['Na opção 1a, clique em <b>Marcadores individuais</b> e digite <code>Selene</code>.', 'Os marcadores começam como COI, 12S e CYTB: clique em <b>12S</b> para retirá-lo e em <b>16S</b> para incluí-lo. Mantenha <b>Buscar também no BOLD Systems</b> ligado.', 'Clique em <b>Buscar</b>.', 'Na revisão, abra <b>Selecionar</b> e escolha <b>Um espécime por espécie</b>; depois clique em <b>Importar</b>.', 'Em <b>Ligar marcadores por espécime</b>, confira as ligações sugeridas e clique em <b>Usar uma linha por espécime</b>.'],
            ['En la opción 1a, haga clic en <b>Marcadores individuales</b> y escriba <code>Selene</code>.', 'Los marcadores empiezan como COI, 12S y CYTB: haga clic en <b>12S</b> para quitarlo y en <b>16S</b> para añadirlo. Mantenga activado <b>Buscar también en BOLD Systems</b>.', 'Haga clic en <b>Buscar</b>.', 'En la revisión, abra <b>Seleccionar</b> y elija <b>Un espécimen por especie</b>; luego haga clic en <b>Importar</b>.', 'En <b>Unir marcadores por espécimen</b>, revise los vínculos sugeridos y haga clic en <b>Usar una fila por espécimen</b>.']),
          see: T('201 records found; 17 imported (one specimen per species, its record of each marker), from GenBank and BOLD.', '201 registros encontrados; 17 importados (um espécime por espécie, com o seu registro de cada marcador), do GenBank e do BOLD.', '201 registros encontrados; 17 importados (un espécimen por especie, con su registro de cada marcador), de GenBank y BOLD.'),
          tip: T('Joining markers of different individuals in one row (composite taxa) is fine for relationships between species, not for species delimitation: there, each tip must be one individual.', 'Reunir marcadores de indivíduos diferentes em uma linha (táxons compostos) serve para relações entre espécies, não para delimitação: nela, cada ponta deve ser um indivíduo.', 'Unir marcadores de individuos distintos en una fila (taxones compuestos) sirve para relaciones entre especies, no para delimitación: allí, cada punta debe ser un individuo.'),
        },
        {
          id: 'verify', gif: 'markers_verify', where: T('Step 2 · Loaded Records', 'Etapa 2 · Registros Carregados', 'Paso 2 · Registros cargados'),
          title: T('Check the identity of the records', 'Conferir a identidade dos registros', 'Comprobar la identidad de los registros'),
          what: T('As in the genomes tutorial: the COI of each record goes to GenBank BLAST and the BOLD ID Engine, with synonyms resolved by GBIF.', 'Como no tutorial de genomas: o COI de cada registro vai para o BLAST do GenBank e para o BOLD ID Engine, com sinônimos resolvidos pelo GBIF.', 'Como en el tutorial de genomas: el COI de cada registro va a BLAST de GenBank y al BOLD ID Engine, con sinónimos resueltos por GBIF.'),
          do: T(['Click <b>Identify species (GenBank + BOLD)</b>, then <b>Identify</b>.', 'Read the flagged record and close the list.', 'In 2b, keep <b>GBIF</b> and click <b>Fetch taxonomy (GBIF)</b>: the steps after step 2 wait for the taxonomy.'], ['Clique em <b>Identificar espécies (GenBank + BOLD)</b> e depois em <b>Identificar</b>.', 'Leia o registro sinalizado e feche a lista.', 'Em 2b, mantenha <b>GBIF</b> e clique em <b>Buscar taxonomia (GBIF)</b>: as etapas depois da 2 esperam pela taxonomia.'], ['Haga clic en <b>Identificar especies (GenBank + BOLD)</b> y luego en <b>Identificar</b>.', 'Lea el registro marcado y cierre la lista.', 'En 2b, mantenga <b>GBIF</b> y haga clic en <b>Obtener taxonomía (GBIF)</b>: los pasos tras el 2 esperan la taxonomía.']),
          see: T('1 of 17 records flagged: DPND1852-16, filed in BOLD only as “<i>Selene</i>”, matches <i>Selene setapinnis</i> at 100 %. You may rename it in the list (<b>Use</b>) or leave it.',
            '1 de 17 registros sinalizado: DPND1852-16, arquivado no BOLD só como “<i>Selene</i>”, corresponde a <i>Selene setapinnis</i> com 100 %. Você pode renomeá-lo na lista (<b>Usar</b>) ou deixá-lo como está.',
            '1 de 17 registros marcado: DPND1852-16, archivado en BOLD solo como “<i>Selene</i>”, coincide con <i>Selene setapinnis</i> al 100 %. Puede renombrarlo en la lista (<b>Usar</b>) o dejarlo así.'),
        },
        {
          id: 'markers', gif: 'markers_markers', where: T('Step 3 · Features and Markers', 'Etapa 3 · Anotações e Marcadores', 'Paso 3 · Anotaciones y Marcadores'),
          title: T('Choose the markers', 'Escolher os marcadores', 'Elegir los marcadores'),
          what: T('The three markers searched come selected: COI and CYTB as CDS, 16S as rRNA.', 'Os três marcadores buscados vêm selecionados: COI e CYTB como CDS, 16S como rRNA.', 'Los tres marcadores buscados vienen seleccionados: COI y CYTB como CDS, 16S como rRNA.'),
          do: T(['Keep COI, CYTB and 16S selected.'], ['Mantenha COI, CYTB e 16S selecionados.'], ['Mantenga COI, CYTB y 16S seleccionados.']),
          see: T('3 markers; the presence map shows which specimen lacks which marker (they become missing data).', '3 marcadores; o mapa de presença mostra qual espécime não tem qual marcador (viram dados ausentes).', '3 marcadores; el mapa de presencia muestra qué espécimen carece de qué marcador (pasan a ser datos faltantes).'),
        },
        {
          id: 'align', gif: 'markers_align', where: T('Step 4 · Sequence Alignment', 'Etapa 4 · Alinhamento de Sequências', 'Paso 4 · Alineamiento de secuencias'),
          title: T('Align and trim', 'Alinhar e cortar', 'Alinear y recortar'),
          what: T('With an rRNA among the markers, the nucleotide mode aligns all three with MAFFT. SPLACE still finds the reading frame of COI and CYTB in the aligned columns, so trimAl can keep whole codons in them.', 'Com um rRNA entre os marcadores, o modo nucleotídeo alinha os três com o MAFFT. O SPLACE ainda encontra o quadro de leitura do COI e do CYTB nas colunas alinhadas, e o trimAl pode manter códons inteiros neles.', 'Con un rRNA entre los marcadores, el modo nucleótido alinea los tres con MAFFT. SPLACE aún encuentra el marco de lectura de COI y CYTB en las columnas alineadas, y trimAl puede mantener codones enteros en ellos.'),
          do: T(['Keep <b>Nucleotide</b> and click <b>Run MAFFT Alignment (Nucleotide)</b>.', 'Click <b>Yes, set up trimming</b>, then <b>Trim with trimAl</b>.'], ['Mantenha <b>Nucleotídeo</b> e clique em <b>Executar Alinhamento MAFFT (Nucleotídeo)</b>.', 'Clique em <b>Sim, configurar trimagem</b> e depois em <b>Cortar com trimAl</b>.'], ['Mantenga <b>Nucleótido</b> y haga clic en <b>Ejecutar alineamiento MAFFT (Nucleótido)</b>.', 'Haga clic en <b>Sí, configurar el recorte</b> y luego en <b>Recortar con trimAl</b>.']),
          see: T('16S 608 → 525 bp, COI 680 → 651 bp, CYTB 1,141 → 1,107 bp.', '16S 608 → 525 pb, COI 680 → 651 pb, CYTB 1.141 → 1.107 pb.', '16S 608 → 525 pb, COI 680 → 651 pb, CYTB 1.141 → 1.107 pb.'),
        },
        {
          id: 'saturation', gif: 'markers_saturation', where: T('Step 5 · Saturation Test', 'Etapa 5 · Teste de Saturação', 'Paso 5 · Prueba de saturación'),
          title: T('Test saturation', 'Testar a saturação', 'Probar la saturación'),
          what: T('Coding markers are tested by codon position; the 16S, with all its sites.', 'Os marcadores codificadores são testados por posição do códon; o 16S, com todos os sítios.', 'Los marcadores codificantes se prueban por posición del codón; el 16S, con todos sus sitios.'),
          do: T(['Click <b>Run saturation test</b>.'], ['Clique em <b>Executar teste de saturação</b>.'], ['Haga clic en <b>Ejecutar prueba de saturación</b>.']),
          see: T('The 3rd position of CYTB is saturated (slope 0.43, in red); COI and 16S are fine. With so few specimens per marker, read the slopes with care.', 'A 3ª posição do CYTB está saturada (inclinação 0,43, em vermelho); COI e 16S estão bem. Com tão poucos espécimes por marcador, leia as inclinações com cuidado.', 'La 3.ª posición de CYTB está saturada (pendiente 0,43, en rojo); COI y 16S están bien. Con tan pocos especímenes por marcador, lea las pendientes con cuidado.'),
        },
        {
          id: 'matrix', gif: 'markers_matrix', where: T('Step 6 · Concatenate and NEXUS', 'Etapa 6 · Concatenar e NEXUS', 'Paso 6 · Concatenar y NEXUS'),
          title: T('Build the supermatrix', 'Montar a supermatriz', 'Construir la supermatriz'),
          what: T('The three markers are joined by specimen; a marker a specimen lacks is coded as missing data.', 'Os três marcadores são unidos por espécime; o marcador que falta a um espécime é codificado como dado ausente.', 'Los tres marcadores se unen por espécimen; el marcador que le falta a un espécimen se codifica como dato faltante.'),
          do: T(['Click <b>Use as outgroup</b> under the suggestion.', 'Click <b>Build supermatrix</b>.'], ['Clique em <b>Usar como grupo externo</b> abaixo da sugestão.', 'Clique em <b>Gerar supermatriz</b>.'], ['Haga clic en <b>Usar como grupo externo</b> debajo de la sugerencia.', 'Haga clic en <b>Generar supermatriz</b>.']),
          see: T('Outgroup: <i>Selene brownii</i> (KUT-5857). 14 taxa × 2,283 sites, 7 partitions, 58.5 % missing data.', 'Grupo externo: <i>Selene brownii</i> (KUT-5857). 14 táxons × 2.283 sítios, 7 partições, 58,5 % de dados ausentes.', 'Grupo externo: <i>Selene brownii</i> (KUT-5857). 14 taxones × 2.283 sitios, 7 particiones, 58,5 % de datos faltantes.'),
        },
        {
          id: 'tree', gif: 'markers_tree', where: T('Step 7 · Phylogenetic Inference', 'Etapa 7 · Inferência Filogenética', 'Paso 7 · Inferencia filogenética'),
          title: T('Infer the tree', 'Inferir a árvore', 'Inferir el árbol'),
          what: T('IQ-TREE 3 with ModelFinder, merged partitions, UFBoot and SH-aLRT, fixed seed.', 'IQ-TREE 3 com ModelFinder, partições fundidas, UFBoot e SH-aLRT, semente fixa.', 'IQ-TREE 3 con ModelFinder, particiones fusionadas, UFBoot y SH-aLRT, semilla fija.'),
          do: T(['Click <b>Run IQ-TREE3</b>.'], ['Clique em <b>Executar IQ-TREE3</b>.'], ['Haga clic en <b>Ejecutar IQ-TREE3</b>.']),
          see: T('Log-likelihood −4,689.84.', 'Log-verossimilhança −4.689,84.', 'Log-verosimilitud −4.689,84.'),
        },
        {
          id: 'figure', gif: 'markers_figure', where: T('Step 8 · Tree Viewer', 'Etapa 8 · Visualizar Árvore', 'Paso 8 · Visualizar Árbol'),
          title: T('Edit the figure and copy the methods', 'Editar a figura e copiar os métodos', 'Editar la figura y copiar los métodos'),
          what: T('The methods text also reports the marker queries (saved in <code>00_ncbi/marker_queries.txt</code>), the BOLD records and how the markers were joined.', 'O texto de métodos também relata as consultas de cada marcador (guardadas em <code>00_ncbi/marker_queries.txt</code>), os registros do BOLD e como os marcadores foram reunidos.', 'El texto de métodos también informa las consultas de cada marcador (guardadas en <code>00_ncbi/marker_queries.txt</code>), los registros de BOLD y cómo se unieron los marcadores.'),
          do: T(['Click <b>Open the tree editor</b>; close it with <b>Done</b>.', 'Click <b>Copy text and references</b> under <b>Methods text</b>.'], ['Clique em <b>Abrir o editor da árvore</b>; feche com <b>Concluir</b>.', 'Clique em <b>Copiar texto e referências</b> em <b>Texto de métodos</b>.'], ['Haga clic en <b>Abrir el editor del árbol</b>; ciérrelo con <b>Listo</b>.', 'Haga clic en <b>Copiar texto y referencias</b> en <b>Texto de métodos</b>.']),
          see: T('The tree of the genus, with the voucher of each specimen in its label.', 'A árvore do gênero, com o voucher de cada espécime no rótulo.', 'El árbol del género, con el voucher de cada espécimen en su etiqueta.'),
        },
      ],
    },
    // ------------------------------------------------------------ 3. barcodes
    {
      id: 'barcodes',
      title: T('Specimen barcodes', 'Barcodes de espécimes', 'Códigos de barras de especímenes'),
      sub: T('46 unidentified COI barcodes', '46 barcodes de COI sem nome', '46 códigos de barras de COI sin nombre'),
      intro: T(
        `<p>You will identify 46 COI barcodes of carangid fishes from Mozambique whose names were removed (codes MZ001–MZ399, from <a href="https://doi.org/10.1371/journal.pone.0293345">Muhala et al. 2024</a>), compare the names with the published ones, align them keeping the reading frame, test saturation, build the tree and delimit the species with five methods.</p>`,
        `<p>Você vai identificar 46 barcodes de COI de peixes carangídeos de Moçambique cujos nomes foram removidos (códigos MZ001–MZ399, de <a href="https://doi.org/10.1371/journal.pone.0293345">Muhala et al. 2024</a>), comparar os nomes com os publicados, alinhá-los mantendo o quadro de leitura, testar a saturação, construir a árvore e delimitar as espécies com cinco métodos.</p>`,
        `<p>Identificará 46 códigos de barras de COI de peces carángidos de Mozambique cuyos nombres se eliminaron (códigos MZ001–MZ399, de <a href="https://doi.org/10.1371/journal.pone.0293345">Muhala et al. 2024</a>), comparará los nombres con los publicados, los alineará manteniendo el marco de lectura, probará la saturación, construirá el árbol y delimitará las especies con cinco métodos.</p>`),
      files: [
        ['data/carangidae_coi_unidentified.fasta', T('46 barcodes, 16 species · this tutorial', '46 barcodes, 16 espécies · este tutorial', '46 códigos de barras, 16 especies · este tutorial')],
        ['data/mozambique_coi_unidentified.fasta', T('399 barcodes, 142 species · the whole study', '399 barcodes, 142 espécies · o estudo inteiro', '399 códigos de barras, 142 especies · el estudio completo')],
        ['data/mozambique_coi_key.csv', T('The published names · open it only at the end', 'Os nomes publicados · abra só no final', 'Los nombres publicados · ábralo solo al final')],
        ['data/carangidae_barcodes.splc', T('The finished project (open it in SPLACE)', 'O projeto pronto (abra no SPLACE)', 'El proyecto terminado (ábralo en SPLACE)')],
      ],
      steps: [
        {
          id: 'load', gif: 'barcodes_load', where: T('Step 1 · Load Data', 'Etapa 1 · Carregar Dados', 'Paso 1 · Cargar datos'),
          title: T('Load the barcodes', 'Carregar os barcodes', 'Cargar los códigos de barras'),
          what: T('The organizer reads each FASTA header and splits it into sample and marker (<code>MZ005_COI</code> → sample MZ005, marker COI), then writes one FASTA per marker.', 'O organizador lê cada cabeçalho FASTA e o divide em amostra e marcador (<code>MZ005_COI</code> → amostra MZ005, marcador COI) e grava um FASTA por marcador.', 'El organizador lee cada encabezado FASTA y lo divide en muestra y marcador (<code>MZ005_COI</code> → muestra MZ005, marcador COI) y escribe un FASTA por marcador.'),
          do: T(['Drop <code>carangidae_coi_unidentified.fasta</code> on option 1d (or click it to browse).', 'Keep the split proposed and click <b>Create 1 marker FASTA files</b>.'], ['Solte <code>carangidae_coi_unidentified.fasta</code> na opção 1d (ou clique nela para procurar o arquivo).', 'Mantenha a divisão proposta e clique em <b>Gerar 1 FASTAs de marcador</b>.'], ['Suelte <code>carangidae_coi_unidentified.fasta</code> en la opción 1d (o haga clic en ella para buscar el archivo).', 'Mantenga la división propuesta y haga clic en <b>Generar 1 FASTA de marcador</b>.']),
          see: T('46 samples × 1 marker (COI).', '46 amostras × 1 marcador (COI).', '46 muestras × 1 marcador (COI).'),
        },
        {
          id: 'identify', gif: 'barcodes_identify', where: T('Step 2 · Loaded Records', 'Etapa 2 · Registros Carregados', 'Paso 2 · Registros cargados'),
          title: T('Identify the specimens', 'Identificar os espécimes', 'Identificar los especímenes'),
          what: T('All the barcodes go to GenBank BLAST (two requests) and to the BOLD ID Engine (one). For each specimen SPLACE shows the species found by each source, with the identity, and keeps the best match at 98 % or more as its name; below that, the closest species is only a relative. The names can be edited, and the official BOLD submission sheet is written with them.',
            'Todos os barcodes vão para o BLAST do GenBank (duas requisições) e para o BOLD ID Engine (uma). Para cada espécime, o SPLACE mostra a espécie encontrada por cada fonte, com a identidade, e mantém como nome o melhor resultado com 98 % ou mais; abaixo disso, a espécie mais próxima é apenas aparentada. Os nomes podem ser editados, e a planilha oficial de submissão ao BOLD é gravada com eles.',
            'Todos los códigos de barras van a BLAST de GenBank (dos solicitudes) y al BOLD ID Engine (una). Para cada espécimen, SPLACE muestra la especie encontrada por cada fuente, con la identidad, y conserva como nombre el mejor resultado con 98 % o más; por debajo, la especie más cercana es solo emparentada. Los nombres se pueden editar, y la planilla oficial de envío a BOLD se escribe con ellos.'),
          do: T(['Turn on <b>These sequences are DNA barcodes</b> (barcode marker: COI).', 'Click <b>Identify specimens</b>.', 'Click <b>Export BOLD spreadsheet (.xlsx)</b> to save the sheet with the names kept.'], ['Ligue <b>Estas sequências são DNA barcodes</b> (marcador: COI).', 'Clique em <b>Identificar espécimes</b>.', 'Clique em <b>Exportar planilha do BOLD (.xlsx)</b> para gravar a planilha com os nomes mantidos.'], ['Active <b>Estas secuencias son DNA barcodes</b> (marcador: COI).', 'Haga clic en <b>Identificar especímenes</b>.', 'Haga clic en <b>Exportar planilla de BOLD (.xlsx)</b> para guardar la planilla con los nombres conservados.']),
          see: T('46 of 46 barcodes named at 98 % or more. Use the next block to compare them with the published names.', '46 de 46 barcodes recebem nome com 98 % ou mais. Use o bloco seguinte para compará-los com os nomes publicados.', '46 de 46 códigos de barras reciben nombre con 98 % o más. Use el bloque siguiente para compararlos con los nombres publicados.'),
          checker: true,
        },
        {
          id: 'align', gif: 'barcodes_align', where: T('Step 4 · Sequence Alignment', 'Etapa 4 · Alinhamento de Sequências', 'Paso 4 · Alineamiento de secuencias'),
          title: T('Align and trim, keeping the reading frame', 'Alinhar e cortar mantendo o quadro de leitura', 'Alinear y recortar manteniendo el marco de lectura'),
          what: T('The barcodes start at different codon positions. After the MAFFT alignment, SPLACE finds the frame of the aligned columns with the genetic code chosen and marks COI as protein-coding; the trimming then removes whole codons only.', 'Os barcodes começam em posições diferentes do códon. Depois do alinhamento pelo MAFFT, o SPLACE encontra o quadro das colunas alinhadas com o código genético escolhido e marca o COI como codificador; o corte então remove só códons inteiros.', 'Los códigos de barras empiezan en posiciones distintas del codón. Tras el alineamiento con MAFFT, SPLACE encuentra el marco de las columnas alineadas con el código genético elegido y marca el COI como codificante; el recorte entonces elimina solo codones enteros.'),
          do: T(['In <b>Genetic code</b>, choose <b>Vertebrate mitochondrial (NCBI 2)</b> (with the standard code, TGA reads as a stop).', 'Keep <b>Nucleotide</b> and click <b>Run MAFFT Alignment (Nucleotide)</b>.', 'Click <b>Yes, set up trimming</b>, choose <b>Keep the reading frame</b> (a project made of FASTA files trims column by column unless you ask) and click <b>Trim with trimAl -backtrans</b>.'],
            ['Em <b>Código genético</b>, escolha <b>Vertebrate mitochondrial (NCBI 2)</b> (com o código padrão, TGA é lido como parada).', 'Mantenha <b>Nucleotídeo</b> e clique em <b>Executar Alinhamento MAFFT (Nucleotídeo)</b>.', 'Clique em <b>Sim, configurar trimagem</b>, escolha <b>Manter o quadro de leitura</b> (um projeto de arquivos FASTA corta coluna a coluna, a menos que você peça) e clique em <b>Cortar com trimAl -backtrans</b>.'],
            ['En <b>Código genético</b>, elija <b>Vertebrate mitochondrial (NCBI 2)</b> (con el código estándar, TGA se lee como parada).', 'Mantenga <b>Nucleótido</b> y haga clic en <b>Ejecutar alineamiento MAFFT (Nucleótido)</b>.', 'Haga clic en <b>Sí, configurar el recorte</b>, elija <b>Mantener el marco de lectura</b> (un proyecto de archivos FASTA recorta columna a columna, salvo que lo pida) y haga clic en <b>Recortar con trimAl -backtrans</b>.']),
          see: T('46 sequences, 622 positions after the alignment and 546 after trimming (182 codons).', '46 sequências, 622 posições após o alinhamento e 546 após o corte (182 códons).', '46 secuencias, 622 posiciones tras el alineamiento y 546 tras el recorte (182 codones).'),
        },
        {
          id: 'saturation', gif: 'barcodes_saturation', where: T('Step 5 · Saturation Test', 'Etapa 5 · Teste de Saturação', 'Paso 5 · Prueba de saturación'),
          title: T('Test saturation by codon position', 'Testar a saturação por posição do códon', 'Probar la saturación por posición del codón'),
          what: T('The same test as in the genomes tutorial, on the single COI alignment.', 'O mesmo teste do tutorial de genomas, no alinhamento único do COI.', 'La misma prueba que en el tutorial de genomas, en el único alineamiento de COI.'),
          do: T(['Click <b>Run saturation test</b>.'], ['Clique em <b>Executar teste de saturação</b>.'], ['Haga clic en <b>Ejecutar prueba de saturación</b>.']),
          see: T('The 3rd position is saturated (slope 0.23); SPLACE suggests leaving it out. For a delimitation tree you may still keep it: the most recent splits live in it.', 'A 3ª posição está saturada (inclinação 0,23); o SPLACE sugere excluí-la. Para uma árvore de delimitação você pode mantê-la: as separações mais recentes estão nela.', 'La 3.ª posición está saturada (pendiente 0,23); SPLACE sugiere excluirla. Para un árbol de delimitación puede mantenerla: las separaciones más recientes están en ella.'),
        },
        {
          id: 'tree', gif: 'barcodes_tree', where: T('Steps 6 and 7', 'Etapas 6 e 7', 'Pasos 6 y 7'),
          title: T('Outgroup, matrix and tree', 'Grupo externo, matriz e árvore', 'Grupo externo, matriz y árbol'),
          what: T('The most distant group of barcodes is suggested as the outgroup; the matrix is partitioned by codon position; IQ-TREE 3 infers the tree with UFBoot and SH-aLRT.', 'O grupo de barcodes mais distante é sugerido como grupo externo; a matriz é particionada por posição do códon; o IQ-TREE 3 infere a árvore com UFBoot e SH-aLRT.', 'El grupo de códigos de barras más distante se sugiere como grupo externo; la matriz se particiona por posición del codón; IQ-TREE 3 infiere el árbol con UFBoot y SH-aLRT.'),
          do: T(['Click <b>Use as outgroup</b>, then <b>Build supermatrix</b>.', 'Click <b>Run IQ-TREE3</b>.'], ['Clique em <b>Usar como grupo externo</b> e depois em <b>Gerar supermatriz</b>.', 'Clique em <b>Executar IQ-TREE3</b>.'], ['Haga clic en <b>Usar como grupo externo</b> y luego en <b>Generar supermatriz</b>.', 'Haga clic en <b>Ejecutar IQ-TREE3</b>.']),
          see: T('Outgroup MZ194, MZ313, MZ103, MZ102 and MZ318; log-likelihood −2,895.18 with one thread.', 'Grupo externo MZ194, MZ313, MZ103, MZ102 e MZ318; log-verossimilhança −2.895,18 com um thread.', 'Grupo externo MZ194, MZ313, MZ103, MZ102 y MZ318; log-verosimilitud −2.895,18 con un hilo.'),
        },
        {
          id: 'delimit', gif: 'barcodes_delimit', where: T('Step 7 · Species delimitation', 'Etapa 7 · Delimitação de espécies', 'Paso 7 · Delimitación de especies'),
          title: T('Delimit the species with five methods', 'Delimitar as espécies com cinco métodos', 'Delimitar las especies con cinco métodos'),
          what: T('PTP and mPTP (mPTP program) and GMYC (on an ultrametric tree from LSD2) run on the tree; ASAP and ABGD on the alignment, with K2P distances. Each result shows the number of species, its significance and the parameters, and goes to the figure as a column.', 'PTP e mPTP (programa mPTP) e GMYC (sobre uma árvore ultramétrica do LSD2) rodam na árvore; ASAP e ABGD, no alinhamento, com distâncias K2P. Cada resultado mostra o número de espécies, a significância e os parâmetros, e vai para a figura como uma coluna.', 'PTP y mPTP (programa mPTP) y GMYC (sobre un árbol ultramétrico de LSD2) se ejecutan sobre el árbol; ASAP y ABGD, sobre el alineamiento, con distancias K2P. Cada resultado muestra el número de especies, su significación y los parámetros, y pasa a la figura como una columna.'),
          do: T(['In <b>ABGD gap width (X)</b>, type <code>1.0</code> (with the default 1.5, ABGD finds one group in these barcodes and itself advises a lower X).', 'Click <b>Delimit species</b>.'], ['Em <b>ABGD: largura do gap (X)</b>, digite <code>1.0</code> (com o padrão 1,5, o ABGD acha um único grupo nesses barcodes e ele mesmo recomenda um X menor).', 'Clique em <b>Delimitar espécies</b>.'], ['En <b>ABGD: ancho del gap (X)</b>, escriba <code>1.0</code> (con el valor por defecto 1,5, ABGD encuentra un solo grupo en estos códigos y él mismo recomienda un X menor).', 'Haga clic en <b>Delimitar especies</b>.']),
          see: T('PTP 16, mPTP 7, GMYC 4, ASAP 23 and ABGD 17 species; the study recognised 16.', 'PTP 16, mPTP 7, GMYC 4, ASAP 23 e ABGD 17 espécies; o estudo reconheceu 16.', 'PTP 16, mPTP 7, GMYC 4, ASAP 23 y ABGD 17 especies; el estudio reconoció 16.'),
        },
        {
          id: 'figure', gif: 'barcodes_figure', where: T('Step 8 · Tree Viewer', 'Etapa 8 · Visualizar Árvore', 'Paso 8 · Visualizar Árbol'),
          title: T('Put the delimitations beside the tree', 'Colocar as delimitações ao lado da árvore', 'Poner las delimitaciones junto al árbol'),
          what: T('Each delimitation becomes a column of bars beside the tips; several columns compare the methods in one figure.', 'Cada delimitação vira uma coluna de barras ao lado das pontas; várias colunas comparam os métodos em uma única figura.', 'Cada delimitación se convierte en una columna de barras junto a las puntas; varias columnas comparan los métodos en una sola figura.'),
          do: T(['Click <b>Open the tree editor</b>, open the <b>Labels</b> tab and click the five delimitations under <b>Species delimitation</b>.', 'Click <b>Whole figure</b>; export with <b>Export</b> (SVG or PNG at 300 dpi).'], ['Clique em <b>Abrir o editor da árvore</b>, abra a aba <b>Rótulos</b> e clique nas cinco delimitações em <b>Delimitação de espécies</b>.', 'Clique em <b>Figura inteira</b>; exporte com <b>Exportar</b> (SVG ou PNG a 300 dpi).'], ['Haga clic en <b>Abrir el editor del árbol</b>, abra la pestaña <b>Etiquetas</b> y haga clic en las cinco delimitaciones en <b>Delimitación de especies</b>.', 'Haga clic en <b>Figura completa</b>; exporte con <b>Exportar</b> (SVG o PNG a 300 ppp).']),
          see: T('Five columns beside the 46 tips.', 'Cinco colunas ao lado das 46 pontas.', 'Cinco columnas junto a las 46 puntas.'),
          tip: T('A clade with unexpected relationships? Select it and use <b>Identify by BLAST…</b> to send its tips to GenBank and BOLD again.', 'Um clado com relações inesperadas? Selecione-o e use <b>Identificar por BLAST…</b> para mandar as pontas de novo ao GenBank e ao BOLD.', '¿Un clado con relaciones inesperadas? Selecciónelo y use <b>Identificar por BLAST…</b> para enviar sus puntas de nuevo a GenBank y BOLD.'),
        },
        {
          id: 'methods', gif: 'barcodes_methods', where: T('Step 8 · Methods text', 'Etapa 8 · Texto de métodos', 'Paso 8 · Texto de métodos'),
          title: T('Copy the methods text', 'Copiar o texto de métodos', 'Copiar el texto de métodos'),
          what: T('The paragraph describes this run: the identification (sources, parameters, threshold), the alignment and trimming, saturation, the tree and the five delimitations with their settings, with the references and the versions of the programs.', 'O parágrafo descreve esta execução: a identificação (fontes, parâmetros, limiar), o alinhamento e o corte, a saturação, a árvore e as cinco delimitações com as suas configurações, com as referências e as versões dos programas.', 'El párrafo describe esta ejecución: la identificación (fuentes, parámetros, umbral), el alineamiento y el recorte, la saturación, el árbol y las cinco delimitaciones con su configuración, con las referencias y las versiones de los programas.'),
          do: T(['Click <b>Copy text and references</b>.', 'Save the project: anyone can open the .splc and check every step without running it again.'], ['Clique em <b>Copiar texto e referências</b>.', 'Salve o projeto: qualquer pessoa pode abrir o .splc e conferir cada etapa sem rodar de novo.'], ['Haga clic en <b>Copiar texto y referencias</b>.', 'Guarde el proyecto: cualquiera puede abrir el .splc y revisar cada paso sin volver a ejecutarlo.']),
          see: T('A methods paragraph that cites, among others, BLAST, BOLD, MAFFT, trimAl, PhyKIT, IQ-TREE 3, mPTP, LSD2, GMYC, ASAP and ABGD.', 'Um parágrafo de métodos que cita, entre outros, BLAST, BOLD, MAFFT, trimAl, PhyKIT, IQ-TREE 3, mPTP, LSD2, GMYC, ASAP e ABGD.', 'Un párrafo de métodos que cita, entre otros, BLAST, BOLD, MAFFT, trimAl, PhyKIT, IQ-TREE 3, mPTP, LSD2, GMYC, ASAP y ABGD.'),
        },
      ],
    },
    // ------------------------------------------------------------ 4. a saved project
    {
      id: 'project',
      title: T('Open a saved project', 'Abrir um projeto salvo', 'Abrir un proyecto guardado'),
      sub: T('the .splc of each tutorial', 'o .splc de cada tutorial', 'el .splc de cada tutorial'),
      intro: T('<p>A project file (.splc) holds the whole analysis: the records and your edits, every result, the figure as you left it and, in <code>project.json</code>, the parameters of every step. Opening it restores all the steps without running anything; changing a parameter re-runs only the steps that depend on it. Download the project of any tutorial and open it.</p>',
        '<p>Um arquivo de projeto (.splc) guarda a análise inteira: os registros e as suas edições, todos os resultados, a figura como você a deixou e, no <code>project.json</code>, os parâmetros de todas as etapas. Abri-lo restaura todas as etapas sem rodar nada; mudar um parâmetro roda de novo só as etapas que dependem dele. Baixe o projeto de qualquer tutorial e abra-o.</p>',
        '<p>Un archivo de proyecto (.splc) guarda todo el análisis: los registros y sus ediciones, todos los resultados, la figura como la dejó y, en <code>project.json</code>, los parámetros de cada paso. Abrirlo restaura todos los pasos sin ejecutar nada; cambiar un parámetro vuelve a ejecutar solo los pasos que dependen de él. Descargue el proyecto de cualquier tutorial y ábralo.</p>'),
      files: [
        ['data/trachinotus_mitogenomes.splc', T('Tutorial 1 · Trachinotus mitogenomes', 'Tutorial 1 · mitogenomas de Trachinotus', 'Tutorial 1 · mitogenomas de Trachinotus')],
        ['data/selene_markers.splc', T('Tutorial 2 · Selene markers', 'Tutorial 2 · marcadores de Selene', 'Tutorial 2 · marcadores de Selene')],
        ['data/carangidae_barcodes.splc', T('Tutorial 3 · Mozambique barcodes', 'Tutorial 3 · barcodes de Moçambique', 'Tutorial 3 · códigos de barras de Mozambique')],
      ],
      steps: [
        {
          id: 'open', gif: 'project_open', where: T('Top bar', 'Barra superior', 'Barra superior'),
          title: T('Open the project', 'Abrir o projeto', 'Abrir el proyecto'),
          what: T('SPLACE unpacks the project into its own folder and restores every step; the tree, the delimitations and the methods text are there at once.', 'O SPLACE descompacta o projeto em uma pasta própria e restaura todas as etapas; a árvore, as delimitações e o texto de métodos aparecem na hora.', 'SPLACE descomprime el proyecto en su propia carpeta y restaura todos los pasos; el árbol, las delimitaciones y el texto de métodos aparecen al instante.'),
          do: T(['Click the folder icon in the top bar (or press <b>Ctrl+O</b>) and choose the .splc file.'], ['Clique no ícone da pasta na barra superior (ou tecle <b>Ctrl+O</b>) e escolha o arquivo .splc.'], ['Haga clic en el icono de la carpeta en la barra superior (o pulse <b>Ctrl+O</b>) y elija el archivo .splc.']),
          see: T('All eight steps done, as at the end of the tutorial.', 'As oito etapas concluídas, como no fim do tutorial.', 'Los ocho pasos completados, como al final del tutorial.'),
          tip: T('A .splc is a ZIP file: deposit it with the paper so that reviewers and readers can open the analysis.', 'Um .splc é um arquivo ZIP: deposite-o com o artigo para que revisores e leitores possam abrir a análise.', 'Un .splc es un archivo ZIP: deposítelo con el artículo para que revisores y lectores puedan abrir el análisis.'),
        },
      ],
    },
  ];

  // ------------------------------------------------------------ progress
  function loadDone() {
    try { return new Set(JSON.parse(localStorage.getItem(DONE_KEY) || '[]')); } catch (e) { return new Set(); }
  }
  function saveDone(s) {
    try { localStorage.setItem(DONE_KEY, JSON.stringify([...s])); } catch (e) { /* not kept */ }
  }
  let finished = loadDone();
  let current = (location.hash.slice(1).split('-')[0]) || 'genomes';
  if (!SCENARIOS.some(s => s.id === current)) current = 'genomes';

  // ------------------------------------------------------------ checker (barcodes)
  const CHECK = {
    title: T('Compare with the published names', 'Comparar com os nomes publicados', 'Comparar con los nombres publicados'),
    body: T('Open the BOLD spreadsheet, copy the columns <code>SAMPLEID</code> and <code>SPECIES</code> and paste them here.', 'Abra a planilha do BOLD, copie as colunas <code>SAMPLEID</code> e <code>SPECIES</code> e cole aqui.', 'Abra la planilla de BOLD, copie las columnas <code>SAMPLEID</code> y <code>SPECIES</code> y péguelas aquí.'),
    compare: T('Compare', 'Comparar', 'Comparar'),
    example: T('Use the names of the recorded run', 'Usar os nomes da execução gravada', 'Usar los nombres de la ejecución grabada'),
    none: T('Paste lines that start with a sample code (MZ005…).', 'Cole linhas que começam com um código de amostra (MZ005…).', 'Pegue líneas que empiecen con un código de muestra (MZ005…).'),
    same: T('same species', 'mesma espécie', 'misma especie'),
    genus: T('same genus, other species', 'mesmo gênero, outra espécie', 'mismo género, otra especie'),
    other: T('other genus', 'outro gênero', 'otro género'),
    empty: T('without a name', 'sem nome', 'sin nombre'),
    sample: T('Sample', 'Amostra', 'Muestra'), published: T('Published', 'Publicado', 'Publicado'),
    all: T('Every name agrees with the published identification.', 'Todos os nomes concordam com a identificação publicada.', 'Todos los nombres coinciden con la identificación publicada.'),
    note: T('A disagreement is not always an error of SPLACE or of the study: look at the identities, the GenBank record and the BIN before deciding. In the recorded run, MZ170 (published as <i>Decapterus macarellus</i>) matched <i>D. russelli</i> at 100 % in GenBank and BOLD.',
      'Uma discordância nem sempre é erro do SPLACE ou do estudo: veja as identidades, o registro do GenBank e o BIN antes de decidir. Na execução gravada, MZ170 (publicado como <i>Decapterus macarellus</i>) teve 100 % de identidade com <i>D. russelli</i> no GenBank e no BOLD.',
      'Una discrepancia no siempre es un error de SPLACE o del estudio: mire las identidades, el registro de GenBank y el BIN antes de decidir. En la ejecución grabada, MZ170 (publicado como <i>Decapterus macarellus</i>) tuvo 100 % de identidad con <i>D. russelli</i> en GenBank y BOLD.'),
  };

  function checker(lang) {
    return `<div class="block checker"><h4>${tr(CHECK.title, lang)}</h4><p>${tr(CHECK.body, lang)}</p>
      <textarea id="paste" spellcheck="false" placeholder="MZ005	Parastromateus niger&#10;MZ036	Caranx sexfasciatus&#10;…"></textarea>
      <div style="display:flex;gap:8px;margin-top:8px;flex-wrap:wrap"><button class="btn primary small" id="compare" type="button">${tr(CHECK.compare, lang)}</button><button class="btn small" id="example" type="button">${tr(CHECK.example, lang)}</button></div>
      <div id="check-out"></div></div>`;
  }

  function parse(textIn) {
    const out = [];
    for (const raw of textIn.split(/\r?\n/)) {
      const line = raw.trim();
      if (!line || /^sampleid/i.test(line)) continue;
      const m = line.match(/^(MZ\d{3})\b[\s,;|]*(.*)$/i);
      if (!m) continue;
      const name = (m[2].match(/([A-Z][a-z]+)\s+(sp\.|[a-z][a-z-]+)/) || [])[0] || m[2].trim();
      out.push([m[1].toUpperCase(), name]);
    }
    return out;
  }

  function compare(lang) {
    const key = window.SPLACE_KEY || {};
    const rows = parse(document.getElementById('paste').value);
    const out = document.getElementById('check-out');
    if (!rows.length) { out.innerHTML = `<p>${tr(CHECK.none, lang)}</p>`; return; }
    const genus = s => (s || '').split(/\s+/)[0].toLowerCase();
    const norm = s => (s || '').toLowerCase().replace(/\s+/g, ' ').trim();
    const n = { same: 0, genus: 0, other: 0, empty: 0 };
    const list = [];
    for (const [sample, name] of rows) {
      const k = key[sample];
      if (!k) continue;
      const kind = !name ? 'empty' : norm(name) === norm(k[0]) ? 'same' : genus(name) === genus(k[0]) ? 'genus' : 'other';
      n[kind]++;
      if (kind !== 'same') list.push([sample, name, k, kind]);
    }
    out.innerHTML = `<p class="score"><span class="good">${n.same} ${tr(CHECK.same, lang)}</span> · ${n.genus} ${tr(CHECK.genus, lang)} · <span class="bad">${n.other} ${tr(CHECK.other, lang)}</span> · ${n.empty} ${tr(CHECK.empty, lang)}</p>
      ${list.length ? `<table><thead><tr><th>${tr(CHECK.sample, lang)}</th><th>SPLACE</th><th>${tr(CHECK.published, lang)}</th><th>BIN</th><th>GenBank</th></tr></thead><tbody>
        ${list.map(([s, nm, k, kind]) => `<tr><td>${s}</td><td class="${kind === 'other' ? 'bad' : ''}"><i>${nm || '—'}</i></td><td><i>${k[0]}</i></td><td>${k[3] || ''}</td><td><a href="https://www.ncbi.nlm.nih.gov/nuccore/${k[2]}">${k[2]}</a></td></tr>`).join('')}
      </tbody></table>` : `<p>${tr(CHECK.all, lang)}</p>`}
      <p class="tip">${tr(CHECK.note, lang)}</p>`;
  }

  // ------------------------------------------------------------ render
  function list(items) {
    return Array.isArray(items) && items.length > 1 ? `<ol>${items.map(i => `<li>${i}</li>`).join('')}</ol>` : `<p>${Array.isArray(items) ? items[0] : items}</p>`;
  }

  function render(lang) {
    const tabs = document.getElementById('tabs');
    tabs.innerHTML = SCENARIOS.map((s, i) => `<button class="tab" role="tab" type="button" data-scenario="${s.id}" aria-selected="${s.id === current}">
        <span class="n">${i + 1}</span><span><b>${tr(s.title, lang)}</b><small>${tr(s.sub, lang)}</small></span></button>`).join('');
    const s = SCENARIOS.find(x => x.id === current);
    const key = st => `${s.id}-${st.id}`;
    const files = [[RELEASES, UI.app, UI.appSub, false], ...s.files.map(([href, label]) => [href, href.split('/').pop(), label, true])];
    document.getElementById('scenario').innerHTML = `
      <div class="stepbar">${s.steps.map((st, i) => `<a href="#${key(st)}" class="${finished.has(key(st)) ? 'done' : ''}">${i + 1}. ${tr(st.title, lang)}</a>`).join('')}</div>
      <div class="card intro"><div>${tr(s.intro, lang)}</div>
        <div><p class="kicker">${tr(UI.data, lang)}</p><div class="downloads">${files.map(([href, name, label, dl]) =>
          `<a href="${href}"${dl ? ' download' : ''}><b>${tr(name, lang)}</b><span>${tr(label, lang)}</span></a>`).join('')}</div></div></div>
      ${s.steps.map((st, i) => `
        <section class="step" id="${key(st)}">
          <div class="text">
            <div class="label"><span class="n">${i + 1}</span><span class="app">${tr(st.where, lang)}</span></div>
            <h3>${tr(st.title, lang)}</h3>
            <div class="block"><h4>${tr(UI.what, lang)}</h4><p>${tr(st.what, lang)}</p></div>
            <div class="block"><h4>${tr(UI.do, lang)}</h4>${list(tr(st.do, lang))}</div>
            <div class="block expect"><h4>${tr(UI.see, lang)}</h4><p>${tr(st.see, lang)}</p></div>
            ${st.tip ? `<p class="tip">${tr(st.tip, lang)}</p>` : ''}
            ${st.checker ? checker(lang) : ''}
            <label class="done-box"><input type="checkbox" data-step="${key(st)}" ${finished.has(key(st)) ? 'checked' : ''}> ${tr(UI.done, lang)}</label>
          </div>
          <figure class="media">
            <a class="frame" data-zoom="assets/gif/${st.gif}.gif" href="assets/gif/${st.gif}.gif"><img src="assets/gif/${st.gif}.gif" loading="lazy" width="1440" height="900" alt="${tr(st.title, lang)}: ${tr(UI.do, lang).toLowerCase()}"></a>
            <figcaption><span>${tr(UI.zoom, lang)}</span><button class="btn small replay" type="button" data-gif="${st.gif}">↻ ${tr(UI.replay, lang)}</button></figcaption>
          </figure>
        </section>`).join('')}`;
  }

  function show(id, lang) {
    current = id;
    history.replaceState(null, '', `#${id}`);
    render(lang);
    window.scrollTo({ top: document.getElementById('tabs').offsetTop - 60, behavior: 'smooth' });
  }

  document.addEventListener('click', e => {
    const lang = window.SPLACE_LANG || 'en';
    const tab = e.target.closest('.tab');
    if (tab) { show(tab.dataset.scenario, lang); return; }
    const replay = e.target.closest('.replay');
    if (replay) {
      const img = replay.closest('.media').querySelector('img');
      img.src = `assets/gif/${replay.dataset.gif}.gif?t=${Date.now()}`;
      return;
    }
    if (e.target.id === 'compare') { compare(lang); return; }
    if (e.target.id === 'example') {
      document.getElementById('paste').value = ((window.SPLACE_RESULTS || {}).names || []).map(([s, n]) => `${s}\t${n}`).join('\n');
      compare(lang);
    }
  });
  document.addEventListener('change', e => {
    const box = e.target.closest('.done-box input');
    if (!box) return;
    box.checked ? finished.add(box.dataset.step) : finished.delete(box.dataset.step);
    saveDone(finished);
    document.querySelectorAll('.stepbar a').forEach(a => a.classList.toggle('done', finished.has(a.getAttribute('href').slice(1))));
  });
  document.addEventListener('splace:lang', e => {
    const pasted = document.getElementById('paste')?.value || '';
    const y = window.scrollY;
    render(e.detail);
    window.scrollTo(0, y);
    if (pasted && document.getElementById('paste')) { document.getElementById('paste').value = pasted; compare(e.detail); }
  });
  window.addEventListener('load', () => {
    const anchor = location.hash.slice(1);
    if (anchor.includes('-')) document.getElementById(anchor)?.scrollIntoView();
  });
})();
