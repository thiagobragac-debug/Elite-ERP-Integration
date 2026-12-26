import { quantos } from './concordar';
import { tipoPeloProduto } from './campoMemoria';
import { chaveListaCampo } from './listaComCache';
import { comBaixaGuardada } from './modoCampoLista';
import type { HealthPayload, LeituraCochoPayload, ReproEventoPayload } from './offlineJobHandlers';
import type { OfflineJob } from './offlineJobs';
import { supabase } from './supabase';
import { comTratosGuardados } from './tratoCampo';
import type { CochoDia, CochoLote } from '../utils/cocho';
import { hojeBrasilia } from '../utils/date';
import { lerPorIds, lerTudo } from '../utils/supabasePaging';

/**
 * "O que fazer hoje", no início do Campo. A lista não é preenchida por ninguém: sai do que o sistema já sabe,
 * e a linha some quando o lançamento é feito. Só cobra o que a fazenda costuma fazer (tratou, deu nota ou fez
 * checklist nos últimos dias), para não pedir cocho a quem só tem pasto.
 */

export interface VacinaDeHoje {
  item_id: string;
  nome: string;
  produto_id: string | null;
  animais: { id: string; lote_id: string | null; lote_nome: string | null }[];
  /** A data mais antiga entre os vencidos; null quando ninguém venceu. */
  venceu: string | null;
  /** Dia em que o escritório agendou, quando agendou. */
  agendada: string | null;
}
export interface PartoDeHoje {
  animal_id: string;
  brinco: string;
  previsao: string;
}
export interface ChecklistDeHoje {
  maquina_id: string;
  nome: string;
  ultimo: string;
}
export interface TratadosDeHoje {
  dia: string;
  animais: string[];
}

export interface ContextoDeHoje {
  tenantId: string;
  fazendaId: string | null;
  /** O mesmo filtro das outras telas: a fazenda aberta, ou todas as da pessoa. */
  filtro: (query: any) => any;
  /** Só os itens do calendário desta criação; sem ela, os de todas. */
  especieId?: string;
}

type Resposta<T> = Promise<{ data: T[] | null; error?: unknown }>;

/** Quantos dias antes a vaca entra na lista, e por quantos depois da data ainda se procura a cria. */
const DIAS_ANTES_DO_PARTO = 7;
const DIAS_DEPOIS_DO_PARTO = 30;
/** Máquina com checklist nestes dias é de uso diário. */
const DIAS_DE_CHECKLIST = 7;

const somarDias = (iso: string, dias: number): string => {
  const d = new Date(`${iso}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() + dias);
  return d.toISOString().slice(0, 10);
};
const diasEntre = (de: string, ate: string): number =>
  Math.round((Date.parse(`${ate}T12:00:00Z`) - Date.parse(`${de}T12:00:00Z`)) / 86_400_000);
const diaMes = (iso: string): string => iso.slice(5, 10).split('-').reverse().join('/');

/** Quem não pode ver um assunto não tem nada dele para fazer: lista vazia, não falha. */
const semPermissao = (erro: unknown): boolean =>
  (erro as { code?: string } | null)?.code === '42501';

interface Pendencia {
  item_id: string;
  item_nome: string;
  animal_id: string;
  lote_id: string | null;
  lote_nome: string | null;
  vencimento: string | null;
  situacao: 'VENCIDA' | 'A_VENCER' | 'NUNCA';
  agendado_para: string | null;
}

export async function buscarVacinas(c: ContextoDeHoje): Resposta<VacinaDeHoje> {
  const db = supabase as any;
  const hoje = hojeBrasilia();
  const { data, error } = await lerTudo<Pendencia>(
    db
      .rpc('sanidade_calendario_pendencias', { p_dias_aviso: 30 })
      .select(
        'item_id, item_nome, animal_id, lote_id, lote_nome, vencimento, situacao, agendado_para'
      )
      // fora do prazo não se aplica mais; a vencer só entra no dia, ou se o escritório agendou
      .neq('situacao', 'FORA_DO_PRAZO')
      .or(`situacao.in.(VENCIDA,NUNCA),vencimento.lte.${hoje},agendado_para.lte.${hoje}`)
      .order('item_id')
      .order('animal_id')
  );
  if (error) {
    return semPermissao(error) ? { data: [] } : { data: null, error };
  }
  if (data.length === 0) {
    return { data: [] };
  }
  const doCalendario = db
    .from('calendario_sanitario')
    .select('id, produto_id, mes_campanha')
    .eq('tenant_id', c.tenantId)
    .in('id', [...new Set(data.map((p) => p.item_id))]);
  const [itens, daFazenda] = await Promise.all([
    c.especieId ? doCalendario.eq('especie_id', c.especieId) : doCalendario,
    // a função do banco responde pela empresa inteira
    c.fazendaId
      ? lerPorIds<{ id: string }>([...new Set(data.map((p) => p.animal_id))], (bloco) =>
          c.filtro(supabase.from('animais').select('id').in('id', bloco)).order('id')
        ).then((l) => new Set(l.map((a) => a.id)))
      : null,
  ]);
  if (itens.error) {
    return { data: null, error: itens.error };
  }
  const daCriacao = c.especieId ? new Set((itens.data ?? []).map((i: any) => i.id)) : null;
  return {
    data: agruparVacinas(
      data.filter(
        (p) =>
          (!daFazenda || daFazenda.has(p.animal_id)) && (!daCriacao || daCriacao.has(p.item_id))
      ),
      itens.data ?? [],
      hoje
    ),
  };
}

export function agruparVacinas(
  pendencias: Pendencia[],
  itens: { id: string; produto_id: string | null; mes_campanha: number[] | null }[],
  hoje: string
): VacinaDeHoje[] {
  const doItem = new Map(itens.map((i) => [i.id, i]));
  const mes = Number(hoje.slice(5, 7));
  const grupos = new Map<string, VacinaDeHoje>();
  for (const p of pendencias) {
    const item = doItem.get(p.item_id);
    const agendada = p.agendado_para?.slice(0, 10) ?? null;
    // marcada para outro dia; ou campanha que ainda não é deste mês
    const depois = !!agendada && agendada > hoje;
    const foraDaCampanha =
      !agendada &&
      p.situacao === 'NUNCA' &&
      !!item?.mes_campanha?.length &&
      !item.mes_campanha.includes(mes);
    if (depois || foraDaCampanha) {
      continue;
    }
    const g = grupos.get(p.item_id) ?? {
      item_id: p.item_id,
      nome: p.item_nome,
      produto_id: item?.produto_id ?? null,
      animais: [],
      venceu: null,
      agendada: null,
    };
    g.animais.push({ id: p.animal_id, lote_id: p.lote_id, lote_nome: p.lote_nome });
    const vencimento = p.vencimento?.slice(0, 10);
    if (p.situacao === 'VENCIDA' && vencimento && (!g.venceu || vencimento < g.venceu)) {
      g.venceu = vencimento;
    }
    if (agendada && (!g.agendada || agendada < g.agendada)) {
      g.agendada = agendada;
    }
    grupos.set(p.item_id, g);
  }
  return [...grupos.values()];
}

async function buscarPartos(c: ContextoDeHoje): Resposta<PartoDeHoje> {
  const hoje = hojeBrasilia();
  const { data, error } = await (supabase as any).rpc('reproducao_painel', {
    p_fazenda_id: c.fazendaId,
    p_limite: 0,
  });
  if (error || !data) {
    return semPermissao(error) ? { data: [] } : { data: null, error: error ?? 'sem resposta' };
  }
  const alertas = (data.alertas ?? []) as {
    tipo: string;
    animal_id: string;
    brinco: string;
    dias: number;
  }[];
  return {
    data: alertas
      .filter((a) => a.tipo === 'PARTO_PROXIMO' || a.tipo === 'PARTO_ATRASADO')
      .map((a) => ({
        animal_id: a.animal_id,
        brinco: a.brinco,
        previsao: somarDias(hoje, a.tipo === 'PARTO_PROXIMO' ? a.dias : -a.dias),
      })),
  };
}

async function buscarChecklists(c: ContextoDeHoje): Resposta<ChecklistDeHoje> {
  const { data, error } = await c
    .filtro(supabase.from('vw_frota_checklists' as any).select('maquina_id, maquina_nome, data'))
    .gte('data', somarDias(hojeBrasilia(), -DIAS_DE_CHECKLIST))
    .order('data', { ascending: false })
    .limit(1000);
  if (error || !data) {
    return semPermissao(error) ? { data: [] } : { data: null, error };
  }
  const ultimos = new Map<string, ChecklistDeHoje>();
  for (const l of data as { maquina_id: string; maquina_nome: string; data: string }[]) {
    if (!ultimos.has(l.maquina_id)) {
      ultimos.set(l.maquina_id, {
        maquina_id: l.maquina_id,
        nome: l.maquina_nome,
        ultimo: l.data.slice(0, 10),
      });
    }
  }
  if (ultimos.size === 0) {
    return { data: [] };
  }
  // parada na oficina ou fora de uso não sai hoje
  const maquinas = await supabase
    .from('maquinas')
    .select('id, status')
    .eq('tenant_id', c.tenantId)
    .in('id', [...ultimos.keys()]);
  if (maquinas.error) {
    return { data: null, error: maquinas.error };
  }
  const emUso = new Set(
    (maquinas.data ?? [])
      .filter((m) => !['inactive', 'maintenance', 'broken'].includes(String(m.status)))
      .map((m) => m.id)
  );
  return { data: [...ultimos.values()].filter((m) => emUso.has(m.maquina_id)) };
}

/** Animais vacinados ou tratados hoje, para a linha do que já foi feito. */
async function buscarTratados(c: ContextoDeHoje): Resposta<TratadosDeHoje> {
  const dia = hojeBrasilia();
  const { data, error } = await c
    .filtro(supabase.from('sanidade').select('id, animal_id, sanidade_animais(animal_id)'))
    .eq('data_manejo', dia)
    .eq('status', 'REALIZADO')
    .is('deleted_at', null)
    .limit(1000);
  if (error || !data) {
    return semPermissao(error) ? { data: [] } : { data: null, error };
  }
  const animais = new Set<string>();
  for (const l of data as {
    animal_id: string | null;
    sanidade_animais?: { animal_id: string }[] | null;
  }[]) {
    [l.animal_id, ...(l.sanidade_animais ?? []).map((a) => a.animal_id)].forEach(
      (id) => id && animais.add(id)
    );
  }
  return { data: [{ dia, animais: [...animais] }] };
}

/** A tela e o preparo do campo usam a mesma consulta e a mesma chave: o que um guarda, o outro acha. */
const lista = <T>(nome: string, buscar: (c: ContextoDeHoje) => Resposta<T>) => ({
  chave: (c: Pick<ContextoDeHoje, 'tenantId' | 'fazendaId'>) =>
    chaveListaCampo(nome, c.tenantId, c.fazendaId),
  buscar,
});
export const LISTAS_DE_HOJE = {
  vacinas: lista('hoje_vacinas', buscarVacinas),
  partos: lista('hoje_partos', buscarPartos),
  checklists: lista('hoje_checklists', buscarChecklists),
  tratados: lista('hoje_tratados', buscarTratados),
};

/** Para a tarefa abrir só com os animais da linha tocada. */
export interface FiltroDeHoje {
  titulo: string;
  ids: string[];
  /** Todos do mesmo lote: a tarefa já abre nele. */
  loteId?: string;
  /** Item do calendário sanitário, para o manejo contar para ele. */
  item?: { id: string; nome: string; produto_id: string | null };
}

export interface LinhaDeHoje {
  chave: string;
  icone: 'tratar' | 'trato' | 'cocho' | 'nasceu' | 'maquina';
  titulo: string;
  detalhe: string;
  /** Passou do dia: vai em vermelho e a linha sobe para o alto. */
  atraso?: string;
  href: string;
  filtro?: FiltroDeHoje;
}

export interface DadosDeHoje {
  quadro?: CochoDia | null;
  vacinas?: VacinaDeHoje[] | null;
  partos?: PartoDeHoje[] | null;
  checklists?: ChecklistDeHoje[] | null;
  tratados?: TratadosDeHoje[] | null;
  /** Checklists guardados no aparelho, ainda sem envio. */
  checklistsGuardados?: { maquina_id: string; data: string }[];
}

/** "A, B e C"; passando de três, "A, B, C e mais 4". */
export function enumerar(nomes: string[], maximo = 3): string {
  const mostra = nomes.length > maximo + 1 ? nomes.slice(0, maximo) : nomes;
  const resto = nomes.length - mostra.length;
  const partes = resto > 0 ? [...mostra, `mais ${resto.toLocaleString('pt-BR')}`] : mostra;
  return partes.length < 2
    ? (partes[0] ?? '')
    : `${partes.slice(0, -1).join(', ')} e ${partes[partes.length - 1]}`;
}

const tratosPorDia = (l: CochoLote): number => Math.max(1, Number(l.base?.tratos_no_dia) || 1);

/** Lotes que a fazenda trata no cocho: os tratados nos últimos dias e os confinados que entraram agora. */
export function lotesDoTrato(lotes: CochoLote[]): CochoLote[] {
  const comTrato = (l: CochoLote) => !!l.base || l.hoje.tratos > 0;
  const costuma = lotes.some(comTrato);
  return lotes.filter((l) => l.cabecas > 0 && (comTrato(l) || (costuma && l.confinado)));
}
export const faltaTratar = (l: CochoLote): boolean => l.hoje.tratos < tratosPorDia(l);

/** Lotes com nota de cocho: os que receberam nota nos últimos dias e os outros confinados da fazenda. */
export function lotesDaNota(lotes: CochoLote[]): CochoLote[] {
  const comNota = (l: CochoLote) => l.em_manejo_de_cocho || !!l.leitura_do_dia;
  const costuma = lotes.some(comNota);
  return lotes.filter((l) => l.cabecas > 0 && (comNota(l) || (costuma && l.confinado)));
}

const guardados = <P>(jobs: OfflineJob[], kind: OfflineJob['kind']): P[] =>
  jobs.filter((j) => j.kind === kind && j.state === 'pending').map((j) => j.payload as P);

function linhaDoTrato(quadro: CochoDia): LinhaDeHoje | null {
  const lotes = lotesDoTrato(quadro.lotes);
  const faltam = lotes.filter(faltaTratar);
  if (faltam.length === 0) {
    return null;
  }
  // com mais de um trato por dia, contar lotes esconderia o que já foi dado
  const maisDeUm = lotes.some((l) => tratosPorDia(l) > 1);
  const total = maisDeUm ? lotes.reduce((s, l) => s + tratosPorDia(l), 0) : lotes.length;
  const restam = maisDeUm
    ? faltam.reduce((s, l) => s + tratosPorDia(l) - l.hoje.tratos, 0)
    : faltam.length;
  return {
    chave: 'trato',
    icone: 'trato',
    titulo: 'Trato',
    detalhe: `${restam === 1 ? 'Falta' : 'Faltam'} ${restam} de ${quantos(total, maisDeUm ? 'trato' : 'lote', maisDeUm ? 'tratos' : 'lotes')}: ${enumerar(faltam.map((l) => l.nome))}`,
    href: '/rebanho/campo?tarefa=trato',
  };
}

function linhaDaNota(quadro: CochoDia): LinhaDeHoje | null {
  const semNota = lotesDaNota(quadro.lotes).filter((l) => !l.leitura_do_dia);
  return semNota.length === 0
    ? null
    : {
        chave: 'cocho',
        icone: 'cocho',
        titulo: 'Cocho',
        detalhe: `${quantos(semNota.length, 'lote sem nota', 'lotes sem nota')}: ${enumerar(semNota.map((l) => l.nome))}`,
        href: '/rebanho/campo?tarefa=cocho',
      };
}

const haDias = (dias: number): string => (dias === 1 ? 'ontem' : `há ${dias} dias`);

function linhaDaVacina(v: VacinaDeHoje, hoje: string): LinhaDeHoje {
  const lotes = [...new Set(v.animais.map((a) => a.lote_id))];
  const nomes = [...new Set(v.animais.map((a) => a.lote_nome ?? 'sem lote'))];
  const quantosAnimais = quantos(v.animais.length, 'animal', 'animais');
  let quando = 'ainda não aplicada';
  let atraso: string | undefined;
  if (v.venceu) {
    quando = '';
    atraso = `Venceu ${haDias(diasEntre(v.venceu, hoje))}`;
  } else if (v.agendada && v.agendada < hoje) {
    quando = '';
    atraso = `Estava marcada para ${diaMes(v.agendada)}`;
  } else if (v.agendada) {
    quando = 'marcada para hoje';
  }
  const ehVacina = tipoPeloProduto(v.nome) === 'vacina' && !/^vacina/i.test(v.nome.trim());
  const titulo = ehVacina ? `Vacinar: ${v.nome}` : v.nome;
  return {
    chave: `vacina:${v.item_id}`,
    icone: 'tratar',
    titulo,
    detalhe: [`${enumerar(nomes, 2)}, ${quantosAnimais}`, quando].filter(Boolean).join(', '),
    atraso,
    href: '/rebanho/campo?tarefa=tratar',
    filtro: {
      titulo: v.nome,
      ids: v.animais.map((a) => a.id),
      loteId: lotes.length === 1 ? (lotes[0] ?? undefined) : undefined,
      item: { id: v.item_id, nome: v.nome, produto_id: v.produto_id },
    },
  };
}

function linhaDosPartos(partos: PartoDeHoje[], hoje: string): LinhaDeHoje | null {
  const perto = partos
    .filter((p) => {
      const dias = diasEntre(hoje, p.previsao);
      return dias <= DIAS_ANTES_DO_PARTO && dias >= -DIAS_DEPOIS_DO_PARTO;
    })
    .sort((a, b) => a.previsao.localeCompare(b.previsao));
  if (perto.length === 0) {
    return null;
  }
  const passou = perto.filter((p) => p.previsao < hoje);
  const vem = perto.filter((p) => p.previsao >= hoje);
  const nomes = (l: PartoDeHoje[]) => enumerar(l.map((p) => p.brinco));
  return {
    chave: 'partos',
    icone: 'nasceu',
    titulo: 'Perto de parir',
    detalhe: vem.length > 0 ? `${nomes(vem)}, até ${diaMes(vem[vem.length - 1].previsao)}` : '',
    atraso:
      passou.length > 0
        ? `Já ${passou.length === 1 ? 'passou' : 'passaram'} da data: ${nomes(passou)}`
        : undefined,
    href: '/rebanho/campo?tarefa=nasceu',
    filtro: { titulo: 'Perto de parir', ids: perto.map((p) => p.animal_id) },
  };
}

function linhaDoChecklist(faltam: ChecklistDeHoje[]): LinhaDeHoje | null {
  if (faltam.length === 0) {
    return null;
  }
  const uma = faltam.length === 1;
  return {
    chave: 'checklist',
    icone: 'maquina',
    titulo: uma ? `Checklist: ${faltam[0].nome}` : `Checklist de ${faltam.length} máquinas`,
    detalhe: uma ? 'Antes de usar' : `Antes de usar: ${enumerar(faltam.map((m) => m.nome))}`,
    href: `/frota/maquina?aba=checklist${uma ? `&maquina=${faltam[0].maquina_id}` : ''}`,
  };
}

/** Manejo guardado no aparelho já vale: some da lista mesmo sem sinal. */
function semOsGuardados(vacinas: VacinaDeHoje[], jobs: OfflineJob[]): VacinaDeHoje[] {
  const itens = guardados<HealthPayload>(jobs, 'health_event').flatMap((p) => p.itens);
  const mortos = comBaixaGuardada(jobs);
  return vacinas
    .map((v) => {
      const feitos = new Set(
        itens
          .filter(
            (i) =>
              i.calendario_item_id === v.item_id ||
              (!!v.produto_id && i.produto_id === v.produto_id)
          )
          .flatMap((i) => [i.animal_id, ...(i.animal_ids ?? [])])
      );
      return { ...v, animais: v.animais.filter((a) => !feitos.has(a.id) && !mortos.has(a.id)) };
    })
    .filter((v) => v.animais.length > 0);
}

export function montarHoje(
  d: DadosDeHoje,
  jobs: OfflineJob[],
  hoje: string
): { linhas: LinhaDeHoje[]; feito: string } {
  const linhas: (LinhaDeHoje | null)[] = [];
  const feitos: string[] = [];

  if (d.tratados || d.vacinas) {
    const deHoje = (d.tratados ?? []).filter((t) => t.dia === hoje).flatMap((t) => t.animais);
    const naFila = guardados<HealthPayload>(jobs, 'health_event')
      .flatMap((p) => p.itens)
      .filter((i) => i.data_manejo === hoje)
      .flatMap((i) => [i.animal_id, ...(i.animal_ids ?? [])])
      .filter((id): id is string => !!id);
    const n = new Set([...deHoje, ...naFila]).size;
    if (n > 0) {
      feitos.push(quantos(n, 'animal vacinado ou tratado', 'animais vacinados ou tratados'));
    }
  }
  if (d.quadro) {
    const comTratos = comTratosGuardados(d.quadro, jobs);
    const notas = new Set(
      guardados<LeituraCochoPayload>(jobs, 'leitura_cocho')
        .filter((p) => p.data === hoje)
        .map((p) => p.loteId)
    );
    const quadro: CochoDia = {
      ...comTratos,
      lotes: comTratos.lotes.map((l) =>
        notas.has(l.lote_id) && !l.leitura_do_dia
          ? { ...l, leitura_do_dia: { nota: 0, ajuste_pct: 0, observacao: null } }
          : l
      ),
    };
    linhas.push(linhaDoTrato(quadro), linhaDaNota(quadro));
    const tratos = quadro.lotes.reduce((s, l) => s + l.hoje.tratos, 0);
    const comNota = quadro.lotes.filter((l) => l.leitura_do_dia).length;
    if (tratos > 0) {
      feitos.push(quantos(tratos, 'trato', 'tratos'));
    }
    if (comNota > 0) {
      feitos.push(quantos(comNota, 'nota de cocho', 'notas de cocho'));
    }
  }
  if (d.vacinas) {
    linhas.push(...semOsGuardados(d.vacinas, jobs).map((v) => linhaDaVacina(v, hoje)));
  }
  if (d.partos) {
    const fora = comBaixaGuardada(jobs);
    guardados<ReproEventoPayload>(jobs, 'reproducao_evento').forEach((p) => {
      if (p.reproPayload.tipo_evento === 'Parto') {
        fora.add(p.animalId);
      }
    });
    linhas.push(
      linhaDosPartos(
        d.partos.filter((p) => !fora.has(p.animal_id)),
        hoje
      )
    );
  }
  if (d.checklists) {
    const naFila = new Set(
      (d.checklistsGuardados ?? []).filter((c) => c.data === hoje).map((c) => c.maquina_id)
    );
    const feito = (m: ChecklistDeHoje) => m.ultimo >= hoje || naFila.has(m.maquina_id);
    linhas.push(linhaDoChecklist(d.checklists.filter((m) => !feito(m))));
    const n = d.checklists.filter(feito).length;
    if (n > 0) {
      feitos.push(quantos(n, 'checklist', 'checklists'));
    }
  }
  const todas = linhas.filter((l): l is LinhaDeHoje => !!l);
  return {
    linhas: [...todas.filter((l) => l.atraso), ...todas.filter((l) => !l.atraso)],
    feito: enumerar(feitos, 4),
  };
}
