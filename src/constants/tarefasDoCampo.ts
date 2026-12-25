/**
 * Tarefas do Campo: a única lista de nomes, endereços e permissões. O menu, a barra do celular, a busca e
 * a tela inicial do Campo leem daqui, para a mesma tarefa não ter dois nomes.
 */
export type IdTarefaDoCampo =
  | 'pesar'
  | 'tratar'
  | 'apartar'
  | 'mover'
  | 'nasceu'
  | 'morreu'
  | 'trato'
  | 'cocho'
  | 'abastecer'
  | 'maquina';

export interface TarefaDoCampo {
  id: IdTarefaDoCampo;
  title: string;
  href: string;
  permission: string;
  /** "Módulo:Tela" no plano contratado. */
  plano: string;
  grupo: 'No curral' | 'No pasto' | 'Trato e máquina';
  /** Nome curto: divide a linha com a tarefa vizinha. */
  meia?: boolean;
}

export const INICIO_DO_CAMPO = '/rebanho/campo';
export const MAQUINAS_NO_CAMPO = '/frota/campo';

export const TAREFAS_DO_CAMPO: TarefaDoCampo[] = [
  {
    id: 'pesar',
    title: 'Pesar',
    href: `${INICIO_DO_CAMPO}?tarefa=pesar`,
    permission: 'bovinocultura_pesagem',
    plano: 'Bovinocultura:Pesagens & GMD',
    grupo: 'No curral',
  },
  {
    id: 'tratar',
    title: 'Vacinar ou tratar',
    href: `${INICIO_DO_CAMPO}?tarefa=tratar`,
    permission: 'bovinocultura_sanidade',
    plano: 'Bovinocultura:Sanidade',
    grupo: 'No curral',
  },
  {
    id: 'apartar',
    title: 'Mudar de lote',
    href: `${INICIO_DO_CAMPO}?tarefa=apartar`,
    permission: 'bovinocultura_lotes',
    plano: 'Bovinocultura:Lotes',
    grupo: 'No curral',
  },
  {
    id: 'mover',
    title: 'Mudar de pasto',
    href: `${INICIO_DO_CAMPO}?tarefa=mover`,
    permission: 'bovinocultura_pastos',
    plano: 'Bovinocultura:Pastos',
    grupo: 'No pasto',
  },
  {
    id: 'nasceu',
    title: 'Nasceu',
    href: `${INICIO_DO_CAMPO}?tarefa=nasceu`,
    permission: 'bovinocultura_animais',
    plano: 'Bovinocultura:Animais',
    grupo: 'No pasto',
    meia: true,
  },
  {
    id: 'morreu',
    title: 'Morreu',
    href: `${INICIO_DO_CAMPO}?tarefa=morreu`,
    permission: 'bovinocultura_animais',
    plano: 'Bovinocultura:Animais',
    grupo: 'No pasto',
    meia: true,
  },
  {
    id: 'trato',
    title: 'Trato',
    href: '/rebanho/nutricao?lancar=1&de=campo',
    permission: 'bovinocultura_nutricao',
    plano: 'Bovinocultura:Nutrição',
    grupo: 'Trato e máquina',
    meia: true,
  },
  {
    id: 'cocho',
    title: 'Cocho',
    href: `${INICIO_DO_CAMPO}?tarefa=cocho`,
    permission: 'bovinocultura_nutricao',
    plano: 'Bovinocultura:Nutrição',
    grupo: 'Trato e máquina',
    meia: true,
  },
  {
    id: 'abastecer',
    title: 'Abastecer',
    href: `${MAQUINAS_NO_CAMPO}?tarefa=abastecer`,
    permission: 'frota_abastecimento',
    plano: 'Máquina & Frota:Abastecimentos',
    grupo: 'Trato e máquina',
    meia: true,
  },
  {
    id: 'maquina',
    title: 'Uso e defeito',
    href: `${MAQUINAS_NO_CAMPO}?tarefa=maquina`,
    permission: 'frota_apontamentos',
    plano: 'Máquina & Frota:Máquinas no campo',
    grupo: 'Trato e máquina',
    meia: true,
  },
];

/** As mesmas tarefas como linhas do menu, com o que cada uma exige de quem vai lançar. */
export const LINHAS_DO_CAMPO = [
  {
    title: 'Todas as tarefas',
    href: INICIO_DO_CAMPO,
    permission: 'bovinocultura_animais',
    plano: 'Bovinocultura:Modo Campo',
  },
  ...TAREFAS_DO_CAMPO.map(({ title, href, permission, plano }) => ({
    title,
    href,
    permission,
    plano,
  })),
].map((t) => ({
  ...t,
  /** Só aparece para quem pode lançar. */
  escrita: true,
  // a rota do Campo é guardada pela permissão de Animais
  tambem: t.href.startsWith(INICIO_DO_CAMPO) ? 'bovinocultura_animais' : undefined,
}));

/**
 * Para onde o "Campo" do menu leva. Quem não vê animais (tratorista) não abre o início do Campo:
 * vai direto às tarefas de máquina.
 */
export function destinoDoCampo(visiveis: { href: string }[]): string {
  if (visiveis.some((t) => t.href.startsWith(INICIO_DO_CAMPO))) {
    return INICIO_DO_CAMPO;
  }
  return visiveis.some((t) => t.href.startsWith(MAQUINAS_NO_CAMPO))
    ? MAQUINAS_NO_CAMPO
    : (visiveis[0]?.href ?? INICIO_DO_CAMPO);
}
