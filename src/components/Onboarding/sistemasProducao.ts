export const SISTEMAS_PRODUCAO = [
  { id: 'cria', rotulo: 'Cria', pesoAbateKg: 480, lotes: ['Matrizes', 'Bezerros ao pé'] },
  { id: 'recria', rotulo: 'Recria', pesoAbateKg: 480, lotes: ['Recria machos', 'Recria fêmeas'] },
  { id: 'engorda', rotulo: 'Engorda a pasto', pesoAbateKg: 540, lotes: ['Engorda'] },
  {
    id: 'ciclo_completo',
    rotulo: 'Ciclo completo',
    pesoAbateKg: 540,
    lotes: ['Matrizes', 'Recria', 'Engorda'],
  },
  { id: 'confinamento', rotulo: 'Confinamento', pesoAbateKg: 540, lotes: ['Confinamento'] },
];
