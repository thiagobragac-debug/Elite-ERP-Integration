export interface ContagensDeImplantacao {
  fazendaConfigurada: boolean;
  pastos: number;
  lotes: number;
  animais: number;
  contas: number;
  depositos: number;
  /** Entradas de saldo inicial (motivo "Estoque inicial") já lançadas no razão. */
  saldosIniciais: number;
  usuarios: number;
}

export interface PassoDeImplantacao {
  id: string;
  titulo: string;
  descricao: string;
  href: string;
  /** Rótulo do botão principal. */
  acao: string;
  feito: boolean;
  /** Atalho secundário (ex.: cadastrar animal um a um). */
  alternativa?: { rotulo: string; href: string };
}

export const NOME_FAZENDA_PADRAO = 'Fazenda Principal';

/** Fazenda "feita" = nome trocado do padrão de criação da conta e área informada. */
export const fazendaFoiConfigurada = (
  fazendas: { nome: string | null; area_total: number | null }[]
): boolean =>
  fazendas.some(
    (f) => (f.nome ?? '').trim() !== NOME_FAZENDA_PADRAO && Number(f.area_total ?? 0) > 0
  );

/** Os sete passos do primeiro dia; cada um se marca sozinho quando já há dado no banco. */
export const montarPassos = (c: ContagensDeImplantacao): PassoDeImplantacao[] => [
  {
    id: 'fazenda',
    titulo: 'Dê nome à sua fazenda',
    descricao: 'Nome e área em hectares: tudo no sistema fica ligado a ela.',
    href: '/admin/config?tab=farms',
    acao: 'Editar fazenda',
    feito: c.fazendaConfigurada,
  },
  {
    id: 'pastos',
    titulo: 'Cadastre os pastos',
    descricao: 'Área e capacidade: base da lotação (UA/ha).',
    href: '/bovinocultura/pasto',
    acao: 'Abrir pastos',
    feito: c.pastos > 0,
  },
  {
    id: 'lotes',
    titulo: 'Crie os lotes',
    descricao: 'Agrupe os animais por fase (recria, engorda, matrizes…).',
    href: '/bovinocultura/lote',
    acao: 'Abrir lotes',
    feito: c.lotes > 0,
  },
  {
    id: 'animais',
    titulo: 'Traga seu rebanho',
    descricao: 'Importe a planilha (há um modelo para baixar) ou cadastre um a um.',
    href: '/bovinocultura/animal?importar=1',
    acao: 'Importar planilha',
    feito: c.animais > 0,
    alternativa: { rotulo: 'Cadastrar um a um', href: '/bovinocultura/animal' },
  },
  {
    id: 'contas',
    titulo: 'Informe o saldo das contas',
    descricao: 'Cadastre as contas bancárias com o saldo inicial.',
    href: '/financeiro/contas',
    acao: 'Abrir contas',
    feito: c.contas > 0,
  },
  {
    id: 'depositos',
    titulo: 'Cadastre o depósito',
    descricao:
      'Galpão ou almoxarifado onde o estoque fica: o saldo inicial precisa de um depósito.',
    href: '/estoque/deposito',
    acao: 'Abrir depósitos',
    feito: c.depositos > 0,
  },
  {
    id: 'estoque',
    titulo: 'Lance o estoque inicial',
    descricao:
      'Informe de uma vez o que há em cada depósito (quantidade e custo), digitando ou colando a planilha.',
    href: '/estoque/saldo-inicial',
    acao: 'Lançar saldo',
    alternativa: { rotulo: 'Cadastrar insumo um a um', href: '/estoque/insumo' },
    // só vale com o depósito cadastrado e ao menos um saldo inicial de fato lançado
    feito: c.depositos > 0 && c.saldosIniciais > 0,
  },
  {
    id: 'equipe',
    titulo: 'Convide sua equipe',
    descricao: 'Cada pessoa com o perfil certo; as ações ficam registradas por usuário.',
    href: '/admin/usuarios',
    acao: 'Abrir usuários',
    feito: c.usuarios > 1,
  },
];
