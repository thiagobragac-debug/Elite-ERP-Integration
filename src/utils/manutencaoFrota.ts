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
export type TipoOS = 'preventiva' | 'corretiva';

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
export type StatusMaquina = 'active' | 'maintenance' | 'broken' | 'reforming' | 'inactive';

export const STATUS_MAQUINA: { id: StatusMaquina; rotulo: string; classe: string }[] = [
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
type MaquinaMedidor = {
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
