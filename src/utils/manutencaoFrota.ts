import { quantos } from '../lib/concordar';
/**
 * Frota — vocabulário único de ordem de serviço, situação e medidor da máquina.
 *
 * O servidor (migration 20261211120000) converte qualquer grafia antiga para estes valores;
 * as telas só leem e gravam por aqui, para não voltar a existir um status por componente.
 */

// ── Status da ordem de serviço ───────────────────────────────────────────────
export type StatusOS = 'open' | 'in_progress' | 'waiting_parts' | 'completed' | 'cancelled';

export const STATUS_OS: { id: StatusOS; rotulo: string; cor: string; fundo: string }[] = [
  { id: 'open', rotulo: 'Aberta', cor: '#3b82f6', fundo: 'rgba(59, 130, 246, 0.1)' },
  { id: 'in_progress', rotulo: 'Na oficina', cor: '#f59e0b', fundo: 'rgba(245, 158, 11, 0.1)' },
  {
    id: 'waiting_parts',
    rotulo: 'Aguardando peças',
    cor: '#f97316',
    fundo: 'rgba(249, 115, 22, 0.1)',
  },
  { id: 'completed', rotulo: 'Concluída', cor: '#10b981', fundo: 'rgba(16, 185, 129, 0.1)' },
  { id: 'cancelled', rotulo: 'Cancelada', cor: '#94a3b8', fundo: 'rgba(148, 163, 184, 0.15)' },
];

/** OS que ainda pedem ação. */
export const STATUS_OS_ATIVOS: StatusOS[] = ['open', 'in_progress', 'waiting_parts'];
/** OS encerradas (vão para o histórico). */
export const STATUS_OS_ENCERRADOS: StatusOS[] = ['completed', 'cancelled'];
/** OS que deixam a máquina parada (o servidor põe a máquina "em manutenção"). */
export const STATUS_OS_MAQUINA_PARADA: StatusOS[] = ['in_progress', 'waiting_parts'];

const GRAFIAS_STATUS: Record<string, StatusOS> = {
  open: 'open',
  pending: 'open',
  pendente: 'open',
  aberta: 'open',
  aberto: 'open',
  agendada: 'open',
  agendado: 'open',
  in_progress: 'in_progress',
  'em andamento': 'in_progress',
  em_andamento: 'in_progress',
  oficina: 'in_progress',
  'na oficina': 'in_progress',
  scheduled: 'in_progress', // o formulário antigo rotulava 'scheduled' como "Na Oficina"
  waiting_parts: 'waiting_parts',
  'aguardando peças': 'waiting_parts',
  'aguardando pecas': 'waiting_parts',
  aguardando_pecas: 'waiting_parts',
  completed: 'completed',
  concluido: 'completed',
  concluído: 'completed',
  concluida: 'completed',
  concluída: 'completed',
  finalizado: 'completed',
  finalizada: 'completed',
  cancelled: 'cancelled',
  canceled: 'cancelled',
  cancelada: 'cancelled',
  cancelado: 'cancelled',
};

/** Converte qualquer grafia (inclusive as antigas) para o status único. Desconhecido = aberta. */
export function statusOS(valor?: string | null): StatusOS {
  return GRAFIAS_STATUS[(valor || '').trim().toLowerCase()] ?? 'open';
}

export function infoStatusOS(valor?: string | null) {
  const id = statusOS(valor);
  return STATUS_OS.find((s) => s.id === id) ?? STATUS_OS[0];
}

export function rotuloStatusOS(valor?: string | null): string {
  return infoStatusOS(valor).rotulo;
}

export function osAtiva(valor?: string | null): boolean {
  return STATUS_OS_ATIVOS.includes(statusOS(valor));
}

// ── Tipo da ordem de serviço ─────────────────────────────────────────────────
type TipoOS = 'preventiva' | 'corretiva';

export const TIPOS_OS: { id: TipoOS; rotulo: string }[] = [
  { id: 'preventiva', rotulo: 'Preventiva' },
  { id: 'corretiva', rotulo: 'Corretiva' },
];

const GRAFIAS_PREVENTIVA = [
  'preventive',
  'preventiva',
  'preventivo',
  'scheduled',
  'agendada',
  'revisão',
  'revisao',
  'lubrificação',
  'lubrificacao',
];

export function tipoOS(valor?: string | null): TipoOS {
  return GRAFIAS_PREVENTIVA.includes((valor || '').trim().toLowerCase())
    ? 'preventiva'
    : 'corretiva';
}

export function rotuloTipoOS(valor?: string | null): string {
  return tipoOS(valor) === 'preventiva' ? 'Preventiva' : 'Corretiva';
}

// ── Situação da máquina ──────────────────────────────────────────────────────
type StatusMaquina = 'active' | 'maintenance' | 'broken' | 'reforming' | 'inactive';

const STATUS_MAQUINA: { id: StatusMaquina; rotulo: string; classe: string }[] = [
  { id: 'active', rotulo: 'Operacional', classe: 'active' },
  { id: 'maintenance', rotulo: 'Em manutenção', classe: 'warning' },
  { id: 'broken', rotulo: 'Quebrada', classe: 'stopped' },
  { id: 'reforming', rotulo: 'Em reforma', classe: 'warning' },
  { id: 'inactive', rotulo: 'Inativa (baixada)', classe: 'inactive' },
];

export function infoStatusMaquina(valor?: string | null) {
  return STATUS_MAQUINA.find((s) => s.id === valor) ?? STATUS_MAQUINA[0];
}

// ── Medidor (horímetro x hodômetro) ──────────────────────────────────────────
export type MaquinaMedidor = {
  tipo_medidor?: string | null;
  horimetro_atual?: number | string | null;
  quilometragem_atual?: number | string | null;
  ultimo_medidor_revisao?: number | string | null;
  intervalo_revisao?: number | string | null;
};

/** Valores gravados em maquinas.tipo_medidor. */
export const MEDIDOR_HORAS = 'Horímetro';
export const MEDIDOR_KM = 'Odômetro';

/** 'Odômetro'/'Hodômetro' = km; qualquer outro valor (inclusive o antigo 'Horômetro') = horas. */
export function usaKm(tipoMedidor?: string | null): boolean {
  return /od.metro/i.test(tipoMedidor || '');
}

export function unidadeMedidor(maquina?: MaquinaMedidor | null): 'h' | 'km' {
  return usaKm(maquina?.tipo_medidor) ? 'km' : 'h';
}

export function medidorAtual(maquina?: MaquinaMedidor | null): number {
  if (!maquina) {
    return 0;
  }
  return Number(
    (usaKm(maquina.tipo_medidor) ? maquina.quilometragem_atual : maquina.horimetro_atual) || 0
  );
}

/** Intervalo padrão de revisão quando o cadastro não informa. */
export function intervaloRevisaoPadrao(tipoMedidor?: string | null): number {
  return usaKm(tipoMedidor) ? 10000 : 250;
}

/**
 * Quanto falta para a próxima revisão preventiva, contado desde a última preventiva concluída
 * (maquinas.ultimo_medidor_revisao, que o servidor atualiza ao concluir a OS).
 */
export function proximaRevisao(maquina?: MaquinaMedidor | null) {
  const unidade = unidadeMedidor(maquina);
  const atual = medidorAtual(maquina);
  const ultima = Number(maquina?.ultimo_medidor_revisao || 0);
  const intervalo =
    Number(maquina?.intervalo_revisao || 0) || intervaloRevisaoPadrao(maquina?.tipo_medidor);
  const usado = Math.max(0, atual - ultima);
  const restante = intervalo - usado;
  return {
    unidade,
    atual,
    intervalo,
    usado,
    restante: Math.max(0, restante),
    atrasada: restante < 0,
    atraso: restante < 0 ? -restante : 0,
    progresso: Math.min(100, (usado / intervalo) * 100),
  };
}

/** "1.210 h" / "45.500 km" */
export function formatarMedidor(valor: number | string | null | undefined, unidade: 'h' | 'km') {
  const n = Number(valor || 0);
  return `${n.toLocaleString('pt-BR', { maximumFractionDigits: 1 })} ${unidade}`;
}

// ── Plano de manutenção preventiva ───────────────────────────────────────────
export type SituacaoPlano = 'VENCIDA' | 'PROXIMA' | 'EM_DIA';

export const SITUACAO_PLANO: Record<SituacaoPlano, { rotulo: string; cor: string; fundo: string }> =
  {
    VENCIDA: { rotulo: 'Vencida', cor: '#dc2626', fundo: 'rgba(239, 68, 68, 0.12)' },
    PROXIMA: { rotulo: 'Vence em breve', cor: '#b45309', fundo: 'rgba(245, 158, 11, 0.14)' },
    EM_DIA: { rotulo: 'Em dia', cor: '#059669', fundo: 'rgba(16, 185, 129, 0.12)' },
  };

/** Linha da visão vw_frota_plano_preventivo. */
export interface ItemPlano {
  id: string;
  maquina_id: string;
  maquina_nome: string;
  maquina_status: string;
  descricao: string;
  intervalo_medidor: number | null;
  intervalo_dias: number | null;
  ultimo_medidor: number;
  ultima_data: string | null;
  revisao_base: boolean;
  ativo: boolean;
  usa_km: boolean;
  medidor_atual: number;
  restante_medidor: number | null;
  proxima_data: string | null;
  dias_restantes: number | null;
  situacao: SituacaoPlano;
  os_aberta_id: string | null;
}

const fmtN = (n: number) => n.toLocaleString('pt-BR', { maximumFractionDigits: 1 });
const dataBR = (iso?: string | null) => {
  const [a, m, d] = String(iso || '')
    .slice(0, 10)
    .split('-');
  return d ? `${d}/${m}/${a}` : '';
};

/** "30 dias" / "6 meses" / "2 anos" (meses de 30 dias, como o formulário grava). */
function descreveDias(dias: number): string {
  if (dias % 365 === 0 || dias % 360 === 0) {
    const anos = Math.round(dias / 365);
    return `${anos} ${anos === 1 ? 'ano' : 'anos'}`;
  }
  if (dias % 30 === 0) {
    const meses = dias / 30;
    return `${meses} ${meses === 1 ? 'mês' : 'meses'}`;
  }
  return quantos(dias, 'dia', 'dias');
}

/** "a cada 250 h" · "a cada 10.000 km ou 6 meses" */
export function descreveIntervalo(
  i: Pick<ItemPlano, 'intervalo_medidor' | 'intervalo_dias' | 'usa_km'>
) {
  const partes: string[] = [];
  if (i.intervalo_medidor) {
    partes.push(`${fmtN(Number(i.intervalo_medidor))} ${i.usa_km ? 'km' : 'h'}`);
  }
  if (i.intervalo_dias) {
    partes.push(descreveDias(Number(i.intervalo_dias)));
  }
  return partes.length ? `a cada ${partes.join(' ou ')}` : '';
}

/** O que falta (ou quanto passou) para o serviço, pelo medidor e pelo tempo. */
export function descreveProxima(i: ItemPlano): string {
  const un = i.usa_km ? 'km' : 'h';
  const partes: string[] = [];
  if (i.intervalo_medidor !== null && i.restante_medidor !== null) {
    const r = Number(i.restante_medidor);
    partes.push(r <= 0 ? `passou ${fmtN(-r)} ${un}` : `faltam ${fmtN(r)} ${un}`);
  }
  if (i.intervalo_dias !== null && i.dias_restantes !== null) {
    const d = Number(i.dias_restantes);
    partes.push(
      d < 0
        ? `venceu há ${-d} ${-d === 1 ? 'dia' : 'dias'} (${dataBR(i.proxima_data)})`
        : d === 0
          ? 'vence hoje'
          : `vence em ${d} ${d === 1 ? 'dia' : 'dias'} (${dataBR(i.proxima_data)})`
    );
  }
  return partes.join(' · ');
}

/**
 * Planos de partida por tipo de medidor. São intervalos usuais de mercado para começar; o que
 * vale é o manual do fabricante de cada máquina — por isso cada item é editável depois.
 */
export const PLANO_PADRAO: Record<
  'h' | 'km',
  { descricao: string; intervalo_medidor?: number; intervalo_dias?: number }[]
> = {
  h: [
    { descricao: 'Engraxar pinos e articulações', intervalo_medidor: 50 },
    { descricao: 'Óleo do motor e filtro', intervalo_medidor: 250 },
    { descricao: 'Filtros de combustível', intervalo_medidor: 500 },
    { descricao: 'Filtro de ar', intervalo_medidor: 500 },
    { descricao: 'Óleo e filtros da transmissão e do hidráulico', intervalo_medidor: 1000 },
    { descricao: 'Líquido de arrefecimento', intervalo_medidor: 2000, intervalo_dias: 720 },
  ],
  km: [
    { descricao: 'Óleo do motor e filtro', intervalo_medidor: 10000, intervalo_dias: 180 },
    { descricao: 'Alinhamento, balanceamento e rodízio de pneus', intervalo_medidor: 10000 },
    { descricao: 'Filtro de combustível', intervalo_medidor: 20000 },
    { descricao: 'Filtro de ar', intervalo_medidor: 20000, intervalo_dias: 360 },
    { descricao: 'Fluido de freio', intervalo_dias: 720 },
    { descricao: 'Líquido de arrefecimento', intervalo_dias: 720 },
  ],
};

/**
 * Campos de uma máquina que a tela de edição pode regravar. Não inclui o medidor
 * (horímetro/hodômetro avança pelos abastecimentos e ordens de serviço) nem o
 * tipo de medidor. Usado pela tela de Frota e pelo editor da Auditoria.
 */
export function camposEdicaoMaquina(f: any): Record<string, unknown> {
  const num = (v: unknown) => parseFloat(String(v ?? '')) || null;
  const int = (v: unknown) => parseInt(String(v ?? ''), 10) || null;
  const campos: Record<string, unknown> = {
    nome: f.nome,
    patrimonio: f.patrimonio,
    tipo: f.categoria,
    classe: f.classe || 'OUTRO',
    marca: f.marca,
    modelo: f.modelo,
    ano: int(f.ano_fabricacao ?? f.ano),
    ano_modelo: int(f.ano_modelo),
    placa: f.placa,
    chassi: f.chassi,
    combustivel: f.combustivel || null,
    capacidade_tanque: num(f.capacidade_tanque),
    valor_compra: num(f.valor_compra),
    potencia: int(f.potencia),
    peso_operacional: num(f.peso_operacional),
    consumo_estimado: num(f.consumo_estimado),
    status: f.status || 'active',
    observacoes: f.observacoes,
    propriedade: f.propriedade || 'Próprio',
  };
  // FRO-03: custo por hora (ou km) usado enquanto não há custo medido.
  if (f.custo_hora_referencia !== undefined) {
    const c = parseFloat(String(f.custo_hora_referencia ?? '').replace(',', '.'));
    campos.custo_hora_referencia = Number.isFinite(c) && c >= 0 ? c : null;
  }
  // Depreciação por uso (PCT-28 · FRO-03): só quando o formulário traz os campos (o editor da
  // Auditoria não traz); vazio = padrão do tipo.
  if (f.vida_util_uso !== undefined || f.valor_residual_pct !== undefined) {
    campos.data_aquisicao = f.data_aquisicao || null;
    campos.medidor_aquisicao = Math.max(
      parseFloat(String(f.medidor_aquisicao ?? '').replace(',', '.')) || 0,
      0
    );
    campos.vida_util_uso = num(f.vida_util_uso);
    if (f.vida_util_anos !== undefined) {
      const anos = num(f.vida_util_anos);
      campos.vida_util_anos = anos === null ? null : Math.min(Math.max(anos, 1), 50);
    }
    const r = parseFloat(String(f.valor_residual_pct ?? '').replace(',', '.'));
    campos.valor_residual_pct = Number.isFinite(r) ? Math.min(Math.max(r, 0), 90) : null;
  }
  // FRO-16: aluguel (máquina alugada) e juros do capital; só quando o formulário traz os campos
  if (f.garantia_ate !== undefined) {
    campos.garantia_ate = String(f.garantia_ate || '') || null;
    campos.garantia_obs = String(f.garantia_obs || '').trim() || null;
  }
  if (f.aluguel_mensal !== undefined) {
    campos.aluguel_mensal = num(f.aluguel_mensal);
  }
  if (f.taxa_juros_aa !== undefined && String(f.taxa_juros_aa) !== '') {
    const j = parseFloat(String(f.taxa_juros_aa).replace(',', '.'));
    campos.taxa_juros_aa = Number.isFinite(j) ? Math.min(Math.max(j, 0), 100) : 6;
  }
  const intervalo = int(f.intervalo_revisao);
  if (intervalo) {
    campos.intervalo_revisao = intervalo;
  }
  // Faixas do alerta de consumo (% da meta). Só entram quando o formulário traz o campo; em branco
  // volta ao padrão (10% atenção, 20% consumo alto).
  const faixa = (v: unknown, padrao: number) => {
    const n = parseFloat(String(v ?? '').replace(',', '.'));
    return Number.isFinite(n) && n >= 0 ? n : padrao;
  };
  if (f.consumo_alerta_atencao_pct !== undefined || f.consumo_alerta_alto_pct !== undefined) {
    const atencao = faixa(f.consumo_alerta_atencao_pct, 10);
    campos.consumo_alerta_atencao_pct = atencao;
    campos.consumo_alerta_alto_pct = Math.max(faixa(f.consumo_alerta_alto_pct, 20), atencao);
  }
  return campos;
}
