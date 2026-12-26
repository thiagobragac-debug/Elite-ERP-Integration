import { useEffect, useRef } from 'react';
import { useQueries, useQueryClient } from '@tanstack/react-query';
import { useOfflineJobs } from '../contexts/OfflineJobsContext';
import { lerQuadroDoTrato } from '../lib/cochoOffline';
import { useSemSinal } from '../lib/conexao';
import {
  LISTAS_DE_HOJE,
  montarHoje,
  type ContextoDeHoje,
  type DadosDeHoje,
} from '../lib/hojeNoCampo';
import { listaComCache } from '../lib/listaComCache';
import { filaChecklist } from '../pages/Fleet/utils/filasFrota';
import { hojeBrasilia } from '../utils/date';
import { useFarmFilter } from './useFarmFilter';
import { usePermissions } from './usePermissions';
import { useTarefasDoCampo } from './useTarefasDoCampo';

interface Lido {
  dados: Partial<DadosDeHoje>;
  /** null: não veio do servidor nem havia cópia no aparelho. */
  achou: boolean;
  salvoEm: string | null;
}

const MINUTO = 60_000;

/** Uma consulta por assunto que a pessoa lança; quem não lança nele nem pergunta ao servidor. */
export function useHojeNoCampo() {
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const { jobs } = useOfflineJobs();
  const { can } = usePermissions();
  const queryClient = useQueryClient();
  const semSinal = useSemSinal();
  const tarefas = useTarefasDoCampo();
  const lanca = (id: string) => tarefas.some((t) => t.id === id);
  const hoje = hojeBrasilia();
  const fazendaId = isGlobalMode ? null : activeFarmId;
  const pronto = !!activeTenantId && (isGlobalMode || !!activeFarmId);
  const c: ContextoDeHoje = {
    tenantId: activeTenantId ?? '',
    fazendaId,
    filtro: applyFarmFilter,
  };

  const daLista = async (nome: keyof typeof LISTAS_DE_HOJE): Promise<Lido> => {
    const l = LISTAS_DE_HOJE[nome];
    const r = await listaComCache<any>(l.chave(c), () => l.buscar(c));
    return { dados: { [nome]: r.data }, achou: !!r.data, salvoEm: r.salvoEm };
  };
  // o começo da chave é o que as telas já invalidam depois de gravar
  const fontes = [
    {
      nome: 'trato e cocho',
      chave: 'cochoDia',
      vale: MINUTO,
      usa: lanca('trato') || lanca('cocho'),
      ler: async (): Promise<Lido> => {
        const q = await lerQuadroDoTrato(c.tenantId, fazendaId, hoje);
        return { dados: { quadro: q?.quadro }, achou: !!q, salvoEm: q?.salvoEm ?? null };
      },
    },
    {
      nome: 'vacinas',
      chave: 'campoHoje',
      vale: 10 * MINUTO,
      usa: lanca('tratar'),
      ler: () => daLista('vacinas'),
    },
    {
      nome: 'partos',
      chave: 'campoHoje',
      vale: 10 * MINUTO,
      usa: lanca('nasceu'),
      ler: () => daLista('partos'),
    },
    {
      nome: 'checklists',
      chave: 'frota_checklists',
      vale: 10 * MINUTO,
      usa: lanca('maquina') && can('frota', 'write'),
      ler: () => daLista('checklists'),
    },
    {
      // só conta o que já foi feito: se faltar, a lista continua certa
      nome: null,
      chave: 'campoHoje',
      vale: 10 * MINUTO,
      usa: lanca('tratar'),
      ler: () => daLista('tratados'),
    },
  ].filter((f) => f.usa);

  const lidas = useQueries({
    queries: fontes.map((f) => ({
      queryKey: [f.chave, 'hoje', f.nome ?? 'feitos', activeTenantId, fazendaId, hoje],
      queryFn: f.ler,
      enabled: pronto,
      staleTime: f.vale,
      // sem sinal a consulta também roda: ela lê a cópia do aparelho
      networkMode: 'always' as const,
      retry: false,
    })),
  });

  // o sinal voltou: troca a cópia pelo que está no servidor
  const estava = useRef(semSinal);
  useEffect(() => {
    if (estava.current && !semSinal) {
      ['cochoDia', 'campoHoje', 'frota_checklists'].forEach((k) =>
        queryClient.invalidateQueries({ queryKey: [k, 'hoje'] })
      );
    }
    estava.current = semSinal;
  }, [semSinal, queryClient]);

  const carregando = !pronto || lidas.some((l) => l.isPending);
  const dados: DadosDeHoje = Object.assign({}, ...lidas.map((l) => l.data?.dados ?? {}));
  const { linhas, feito } = montarHoje(
    {
      ...dados,
      checklistsGuardados: activeTenantId
        ? filaChecklist.ler(activeTenantId).map((i) => i.registro)
        : [],
    },
    jobs,
    hoje
  );
  // quem não lança trato (ou nota) não vê a linha do outro, embora os dois venham do mesmo quadro
  const visiveis = linhas.filter(
    (l) => (l.icone !== 'trato' && l.icone !== 'cocho') || lanca(l.icone)
  );
  const copias = lidas.map((l) => l.data?.salvoEm).filter((s): s is string => !!s);
  return {
    usa: fontes.length > 0,
    carregando,
    linhas: visiveis,
    feito,
    /** Assuntos que não deu para conferir: sem isto, a lista vazia diria que está tudo feito. */
    faltou: carregando
      ? []
      : fontes.flatMap((f, i) => (f.nome && !lidas[i].data?.achou ? [f.nome] : [])),
    /** A cópia mais antiga em uso, quando não veio do servidor. */
    copiaDe: copias.length > 0 ? copias.reduce((a, b) => (a < b ? a : b)) : null,
  };
}
