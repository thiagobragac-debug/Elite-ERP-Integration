import { concordar, quantos } from '../../../lib/concordar';
import React, { useEffect, useMemo, useState } from 'react';
import { createPortal } from 'react-dom';
import { motion, AnimatePresence } from 'framer-motion';
import { X, Play, Check, Minus, Plus, Syringe, Trash2, AlertTriangle } from 'lucide-react';
import { useMutation, useQuery } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { soDaEspecie } from '../../../constants/especies';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { usePermissions } from '../../../hooks/usePermissions';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { lerTudo, chunk } from '../../../utils/supabasePaging';
import { addDaysISO } from '../../../utils/zootecnia';
import { formatDateBR } from '../../../utils/date';
import { FILTRO_CATEGORIA_TOURO } from '../../../utils/reproducao';
import { STATUS_REBANHO_VIVO } from '../../../utils/animalUtils';
import {
  erroDepositoIA,
  montarIA,
  usaSemenDoEstoque,
  type DadosIA,
} from '../../../utils/estoqueRepro';
import { exigirBaixaDeEstoqueNoServidor, useEstoqueRepro } from './useEstoqueRepro';
import { CampoNumero } from '../../../components/Form/CampoNumero';

interface ProtocolStepExecutorProps {
  isOpen: boolean;
  onClose: () => void;
  etapa: any;
  protocolo: any;
  animais: any[];
  onSuccess: () => void;
}

// Data local (toISOString usa UTC e vira o dia depois das 21h no Brasil)
const hojeLocal = () => {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

const MOTIVOS_PULO = ['Doença', 'Saiu do Lote', 'Morte', 'Recusa', 'Outro'];
const UNIDADES = ['mL', 'mg', 'UI', 'mcg', 'doses', 'comprimido'];
const PRODUTO_LIVRE = '__livre__';
/** O servidor procura a cobertura da matriz até aqui antes do toque. */
const JANELA_COBERTURA_DIAS = 150;
const METODOS = ['Ultrassonografia', 'Palpação Retal'];

type Resultado = 'Prenha' | 'Vazia' | 'Duvidosa';
interface Diagnostico {
  resultado: Resultado | '';
  dias: string;
}
const SEM_DIAGNOSTICO: Diagnostico = { resultado: '', dias: '' };

interface FarmacoExec {
  key: string;
  nome: string;
  dose: string;
  unidade: string;
  /** id do produto do estoque, ou PRODUTO_LIVRE (sem baixa de estoque) */
  produtoId: string;
  depositoId: string;
}

interface ProdutoOpt {
  id: string;
  nome: string;
  is_storable: boolean | null;
}

const novoFarmaco = (): FarmacoExec => ({
  key: crypto.randomUUID(),
  nome: '',
  dose: '',
  unidade: 'mL',
  produtoId: '',
  depositoId: '',
});

export const ProtocolStepExecutor: React.FC<ProtocolStepExecutorProps> = ({
  isOpen,
  onClose,
  etapa,
  protocolo,
  animais,
  onSuccess,
}) => {
  const { activeTenantId, activeFarmId, especieId } = useFarmFilter();
  const { can } = usePermissions();
  const { confirm } = useConfirm();
  const podeEscrever = can('bovinocultura_reproducao', 'write');
  const [dataRealizada, setDataRealizada] = useState(hojeLocal());
  const [notas, setNotas] = useState('');
  const [reagendar, setReagendar] = useState(true);
  // Inseminação: padrão da etapa (touro, sêmen do estoque, partida, inseminador) e exceções por matriz.
  const [ia, setIa] = useState<DadosIA>({});
  const [excecoesIa, setExcecoesIa] = useState<Record<string, DadosIA>>({});
  const updIa = (patch: DadosIA) => setIa((prev) => ({ ...prev, ...patch }));
  const updExcecao = (animalId: string, patch: DadosIA) =>
    setExcecoesIa((prev) => ({ ...prev, [animalId]: { ...prev[animalId], ...patch } }));
  const alternarExcecao = (animalId: string) =>
    setExcecoesIa((prev) => {
      const next = { ...prev };
      if (next[animalId]) {
        delete next[animalId];
      } else {
        next[animalId] = {};
      }
      return next;
    });
  // Estado individual de cada animal: 'aplicado' | 'pulado'
  const [animalStatus, setAnimalStatus] = useState<
    Record<string, { status: 'aplicado' | 'pulado'; motivo?: string }>
  >({});
  const [diagnosticos, setDiagnosticos] = useState<Record<string, Diagnostico>>({});
  const [metodo, setMetodo] = useState(METODOS[0]);
  const [tecnicoDiag, setTecnicoDiag] = useState('');
  const [idadePadrao, setIdadePadrao] = useState('');
  const [farmacos, setFarmacos] = useState<FarmacoExec[]>([]);

  const isFarmaco = etapa?.tipo_acao === 'farmaco';
  const isDiag = etapa?.tipo_acao === 'diagnostico';
  const isIA = etapa?.tipo_acao === 'ia';

  // Só animais que continuam no protocolo e fazem parte do público da etapa (mesma regra do
  // servidor): fármaco/IA "só vazias" exige toque Vazia; o re-diagnóstico inclui a duvidosa.
  const publico: string = etapa?.publico ?? 'TODAS';
  const animaisAtivos = useMemo(
    () =>
      animais.filter((pa) => {
        if ((pa.status ?? 'ativo') !== 'ativo') {
          return false;
        }
        if (publico === 'VAZIAS') {
          return isDiag ? pa.resultado_final !== 'Prenha' : pa.resultado_final === 'Vazia';
        }
        return publico === 'PRENHAS' ? pa.resultado_final === 'Prenha' : true;
      }),
    [animais, publico, isDiag]
  );
  const todosParticipantes: any[] = protocolo?.protocolo_animais || [];
  const encerradas = todosParticipantes.filter((pa) => pa.status === 'concluido').length;

  // Última IATF/monta de cada matriz: com ela a idade da gestação é opcional; sem ela, obrigatória.
  const idsAtivos = useMemo(() => animaisAtivos.map((pa) => pa.animal_id), [animaisAtivos]);
  const { data: coberturas = {} } = useQuery<Record<string, string>>({
    queryKey: ['protocolo_exec_coberturas', etapa?.id, dataRealizada, idsAtivos.length],
    enabled: !!activeTenantId && isOpen && isDiag && !!dataRealizada && idsAtivos.length > 0,
    queryFn: async () => {
      const mapa: Record<string, string> = {};
      for (const ids of chunk(idsAtivos, 150)) {
        const { data, error } = await supabase
          .from('eventos_reprodutivos')
          .select('animal_id, data_evento')
          .eq('tenant_id', activeTenantId!)
          .in('tipo_evento', ['IATF', 'Monta'])
          .or('status.eq.completed,status.is.null')
          .is('deleted_at', null)
          .gte('data_evento', addDaysISO(dataRealizada, -JANELA_COBERTURA_DIAS) ?? dataRealizada)
          .lte('data_evento', dataRealizada)
          .in('animal_id', ids)
          .order('data_evento', { ascending: true });
        if (error) {
          throw error;
        }
        for (const e of data ?? []) {
          mapa[e.animal_id] = e.data_evento;
        }
      }
      return mapa;
    },
  });

  const { data: produtos = [] } = useQuery<ProdutoOpt[]>({
    queryKey: ['protocolo_exec_produtos', activeTenantId],
    enabled: !!activeTenantId && isOpen && isFarmaco,
    queryFn: async () => {
      const { data, error } = await lerTudo<any>(
        supabase
          .from('produtos')
          .select('id, nome, is_storable')
          .eq('tenant_id', activeTenantId!)
          .is('deleted_at', null)
          .order('nome')
          .order('id')
      );
      if (error) {
        throw error;
      }
      return (data || []) as ProdutoOpt[];
    },
  });

  const { data: depositos = [] } = useQuery<{ id: string; nome: string }[]>({
    queryKey: ['protocolo_exec_depositos', activeTenantId, protocolo?.fazenda_id],
    enabled: !!activeTenantId && isOpen && isFarmaco,
    queryFn: async () => {
      let q = supabase
        .from('depositos')
        .select('id, nome, fazenda_id')
        .eq('tenant_id', activeTenantId!)
        .is('deleted_at', null)
        .order('nome');
      const fazenda = protocolo?.fazenda_id || activeFarmId;
      if (fazenda) {
        q = q.or(`fazenda_id.eq.${fazenda},fazenda_id.is.null`);
      }
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return (data || []) as { id: string; nome: string }[];
    },
  });

  const { semens, depositos: depositosIa } = useEstoqueRepro(
    activeTenantId,
    protocolo?.fazenda_id || activeFarmId,
    isOpen && isIA
  );

  // o touro é da criação das fêmeas do protocolo, mesmo aberto por um link com outra criação escolhida
  const especieDoProtocolo = especieId && (todosParticipantes[0]?.especie_id || especieId);
  const { data: touros = [] } = useQuery<{ id: string; brinco: string }[]>({
    queryKey: [
      'protocolo_exec_touros',
      activeTenantId,
      protocolo?.fazenda_id,
      ...(especieDoProtocolo ? [especieDoProtocolo] : []),
    ],
    enabled: !!activeTenantId && isOpen && isIA,
    queryFn: async () => {
      let q = supabase
        .from('animais')
        .select('id, brinco')
        .eq('tenant_id', activeTenantId!)
        .eq('sexo', 'M')
        .or(FILTRO_CATEGORIA_TOURO)
        .in('status', [...STATUS_REBANHO_VIVO])
        .is('deleted_at', null)
        .order('brinco')
        .limit(100);
      if (protocolo?.fazenda_id) {
        q = q.eq('fazenda_id', protocolo.fazenda_id);
      }
      const { data, error } = await soDaEspecie(q, especieDoProtocolo);
      if (error) {
        throw error;
      }
      return (data || []) as { id: string; brinco: string }[];
    },
  });

  // O componente fica montado entre etapas: sem este reset, o "pulado" de uma etapa
  // (e as notas/data) vazava para a seguinte e descartava eventos sem o usuário pedir.
  useEffect(() => {
    if (isOpen) {
      queueMicrotask(() => {
        setAnimalStatus({});
        setDiagnosticos({});
        setTecnicoDiag('');
        setIdadePadrao('');
        setNotas('');
        setReagendar(true);
        setIa({});
        setExcecoesIa({});
        setDataRealizada(hojeLocal());
        const planejados: any[] = Array.isArray(etapa?.farmacos) ? etapa.farmacos : [];
        setFarmacos(
          planejados.length > 0
            ? planejados.map((f) => ({
                key: crypto.randomUUID(),
                nome: f.nome || '',
                dose: f.dose || '',
                unidade: f.unidade || 'mL',
                produtoId: f.produto_id || '',
                depositoId: '',
              }))
            : etapa?.tipo_acao === 'farmaco'
              ? [novoFarmaco()]
              : []
        );
      });
    }
  }, [isOpen, etapa?.id, etapa?.farmacos, etapa?.tipo_acao]);

  const getStatus = (animalId: string) => animalStatus[animalId] ?? { status: 'aplicado' };

  const toggleAnimal = (animalId: string) => {
    setAnimalStatus((prev) => ({
      ...prev,
      [animalId]: {
        status: prev[animalId]?.status === 'pulado' ? 'aplicado' : 'pulado',
        motivo: prev[animalId]?.status === 'pulado' ? undefined : prev[animalId]?.motivo,
      },
    }));
  };

  const setMotivo = (animalId: string, motivo: string) => {
    setAnimalStatus((prev) => ({
      ...prev,
      [animalId]: { status: 'pulado', motivo },
    }));
  };

  const marcarTodos = () => setAnimalStatus({});
  const desmarcarTodos = () => {
    const next: typeof animalStatus = {};
    animaisAtivos.forEach((pa) => {
      next[pa.animal_id] = { status: 'pulado', motivo: 'Outro' };
    });
    setAnimalStatus(next);
  };

  const aplicados = animaisAtivos.filter((pa) => getStatus(pa.animal_id).status === 'aplicado');
  const pulados = animaisAtivos.filter((pa) => getStatus(pa.animal_id).status === 'pulado');

  const produtoPorId = useMemo(() => new Map(produtos.map((p) => [p.id, p])), [produtos]);

  const updFarmaco = (key: string, patch: Partial<FarmacoExec>) =>
    setFarmacos((prev) => prev.map((f) => (f.key === key ? { ...f, ...patch } : f)));

  const escolherProduto = (key: string, produtoId: string) => {
    const p = produtoPorId.get(produtoId);
    updFarmaco(key, { produtoId, nome: p ? p.nome : '', depositoId: '' });
  };

  // ── Validação ──────────────────────────────────────────────────────────────
  const dataFutura = dataRealizada > hojeLocal();
  const dataAntesDoInicio = !!protocolo?.data_inicio && dataRealizada < protocolo.data_inicio;
  const prevista: string = String(etapa?.data_prevista || '').slice(0, 10);
  const atrasada = !!prevista && dataRealizada > prevista;
  const etapasSeguintes = (protocolo?.protocolo_etapas || []).filter(
    (e: any) => e.status === 'pendente' && e.ordem > (etapa?.ordem ?? 0)
  );
  const podeReagendar = atrasada && etapasSeguintes.length > 0;

  const erroFarmacos = (() => {
    if (!isFarmaco || aplicados.length === 0) {
      return null;
    }
    if (farmacos.length === 0) {
      return 'Informe ao menos um fármaco aplicado.';
    }
    for (const f of farmacos) {
      if (!f.produtoId) {
        return 'Selecione o produto de cada fármaco (ou "Outro — sem baixa de estoque").';
      }
      if (f.produtoId === PRODUTO_LIVRE && !f.nome.trim()) {
        return 'Informe o nome do fármaco que não está no estoque.';
      }
      if (!f.dose.trim() || !(Number(f.dose.replace(',', '.')) > 0)) {
        return 'Informe a dose de cada fármaco (número maior que zero).';
      }
      const p = produtoPorId.get(f.produtoId);
      if (p?.is_storable && !f.depositoId) {
        return `Selecione o depósito de onde sai "${p.nome}" para dar baixa no estoque.`;
      }
    }
    return null;
  })();

  const diagDe = (animalId: string) => diagnosticos[animalId] ?? SEM_DIAGNOSTICO;
  const updDiag = (animalId: string, patch: Partial<Diagnostico>) =>
    setDiagnosticos((prev) => ({
      ...prev,
      [animalId]: { ...(prev[animalId] ?? SEM_DIAGNOSTICO), ...patch },
    }));
  const marcarRestantes = (resultado: Resultado) =>
    setDiagnosticos((prev) => {
      const next = { ...prev };
      aplicados.forEach((pa) => {
        if (!next[pa.animal_id]?.resultado) {
          next[pa.animal_id] = { ...(next[pa.animal_id] ?? SEM_DIAGNOSTICO), resultado };
        }
      });
      return next;
    });
  const aplicarIdadePadrao = () =>
    setDiagnosticos((prev) => {
      const next = { ...prev };
      aplicados.forEach((pa) => {
        const d = next[pa.animal_id];
        if (d?.resultado === 'Prenha' && !d.dias) {
          next[pa.animal_id] = { ...d, dias: idadePadrao };
        }
      });
      return next;
    });

  const erroDiag = (() => {
    if (!isDiag) {
      return null;
    }
    const semResultado = aplicados.filter((pa) => !diagDe(pa.animal_id).resultado).length;
    if (semResultado > 0) {
      return concordar(`Falta o resultado de ${semResultado} matriz(es).`);
    }
    for (const pa of aplicados) {
      const d = diagDe(pa.animal_id);
      if (d.resultado !== 'Prenha') {
        continue;
      }
      const brinco = pa.animais?.brinco || '?';
      if (!d.dias && !coberturas[pa.animal_id]) {
        return `Informe os dias de gestação da ${brinco}: ela não tem IATF nem monta lançada nos últimos ${JANELA_COBERTURA_DIAS} dias.`;
      }
      if (d.dias && !(Number(d.dias) >= 25 && Number(d.dias) <= 300)) {
        return `Dias de gestação da ${brinco} precisam ficar entre 25 e 300.`;
      }
    }
    return null;
  })();

  const erroSemen = isIA
    ? erroDepositoIA(
        ia,
        excecoesIa,
        aplicados.map((pa) => pa.animal_id),
        semens
      )
    : null;

  const bloqueio = dataFutura
    ? 'A data de realização não pode ser futura.'
    : dataAntesDoInicio
      ? 'A data não pode ser anterior ao início do protocolo.'
      : erroFarmacos || erroDiag || erroSemen;

  const executeMutation = useMutation({
    mutationFn: async (forcar: boolean) => {
      if (!etapa || !protocolo) {
        return null;
      }
      const dadosIa = isIA
        ? montarIA(
            ia,
            excecoesIa,
            aplicados.map((pa) => pa.animal_id)
          )
        : null;
      if (dadosIa && usaSemenDoEstoque(dadosIa)) {
        await exigirBaixaDeEstoqueNoServidor();
      }
      const { data, error } = await supabase.rpc('executar_etapa_protocolo', {
        p_etapa_id: etapa.id,
        p_tenant_id: activeTenantId,
        p_fazenda_id: protocolo.fazenda_id || activeFarmId || null,
        p_data_realizada: dataRealizada,
        p_notas: notas.trim() || null,
        p_aplicados: aplicados.map((pa) => pa.animal_id),
        p_pulados: pulados.map((pa) => ({
          animal_id: pa.animal_id,
          motivo: getStatus(pa.animal_id).motivo || 'Outro',
        })),
        p_resultados: isDiag
          ? Object.fromEntries(
              aplicados.map((pa) => {
                const d = diagDe(pa.animal_id);
                return [
                  pa.animal_id,
                  {
                    resultado: d.resultado,
                    dias_gestacao: d.resultado === 'Prenha' && d.dias ? Number(d.dias) : null,
                    metodo,
                    tecnico: tecnicoDiag.trim() || null,
                    ...(forcar ? { forcar: true } : {}),
                  },
                ];
              })
            )
          : {},
        p_farmacos: isFarmaco
          ? farmacos.map((f) => ({
              nome: f.nome.trim(),
              dose: f.dose.replace(',', '.').trim(),
              unidade: f.unidade,
              produto_id: f.produtoId && f.produtoId !== PRODUTO_LIVRE ? f.produtoId : null,
              deposito_id: f.depositoId || null,
            }))
          : null,
        p_reagendar: podeReagendar && reagendar,
        p_ia: dadosIa as never,
      });
      if (error) {
        throw error;
      }
      return data as { protocolo_concluido?: boolean; prenhas_encerradas?: number } | null;
    },
    onSuccess: (r) => {
      if (r?.prenhas_encerradas) {
        toast.success(concordar(`${r.prenhas_encerradas} prenha(s) encerrada(s) no protocolo.`));
      }
      if (r?.protocolo_concluido) {
        toast.success('Última etapa concluída: protocolo encerrado.');
      }
      onSuccess();
    },
    onError: async (err: any, forcado: boolean) => {
      // BOV-B-09: toque antes do mínimo do método; quem tem aprovação pode forçar.
      if (
        !forcado &&
        String(err?.message ?? '').includes('lançar forçado') &&
        can('bovinocultura_reproducao', 'approve')
      ) {
        const ok = await confirm({
          title: 'Lançar fora da regra?',
          description: `${err.message}\n\nVocê tem permissão de aprovação. Confira o brinco e a data antes de forçar.`,
          confirmText: 'Lançar mesmo assim',
        });
        if (ok) {
          executeMutation.mutate(true);
        }
        return;
      }
      console.error('Erro ao executar etapa:', err);
      toast.error(`Não foi possível registrar a etapa: ${err?.message || 'erro desconhecido'}`);
    },
  });

  if (!isOpen || !etapa || !podeEscrever) {
    return null;
  }

  return createPortal(
    <AnimatePresence>
      <div
        className="tauze-sidebar-overlay"
        onMouseDown={(e) => {
          if (e.target === e.currentTarget) {
            onClose();
          }
        }}
      >
        <motion.div
          initial={{ x: '100%' }}
          animate={{ x: 0 }}
          exit={{ x: '100%' }}
          transition={{ type: 'spring', damping: 25, stiffness: 200 }}
          className="tauze-sidebar-modal"
          onClick={(e) => e.stopPropagation()}
        >
          {/* Header */}
          <div className="tauze-sidebar-header">
            <div
              className="header-content"
              style={{ display: 'flex', alignItems: 'center', gap: '16px' }}
            >
              <div className="icon-wrapper primary">
                <Play size={20} />
              </div>
              <div>
                <h3>Executar Etapa</h3>
                <p>
                  {etapa.nome_etapa} · {protocolo?.nome}
                </p>
              </div>
            </div>
            <button onClick={onClose}>
              <X size={20} />
            </button>
          </div>

          {/* Body */}
          <div className="tauze-sidebar-body">
            {/* Data e notas */}
            <div className="form-section">
              <div className="form-grid-2">
                <div className="form-group">
                  <label className="form-label">Data de Realização</label>
                  <input
                    type="date"
                    className="form-input"
                    value={dataRealizada}
                    max={hojeLocal()}
                    onChange={(e) => setDataRealizada(e.target.value)}
                  />
                </div>
                <div className="form-group" style={{ gridColumn: 'span 2' }}>
                  <label className="form-label">Observações da Etapa</label>
                  <textarea
                    className="form-input"
                    rows={2}
                    placeholder="Anotações, intercorrências..."
                    value={notas}
                    onChange={(e) => setNotas(e.target.value)}
                  />
                </div>
              </div>
              {podeReagendar && (
                <label
                  style={{
                    display: 'flex',
                    alignItems: 'flex-start',
                    gap: '8px',
                    marginTop: '8px',
                    fontSize: '12px',
                    padding: '8px 12px',
                    borderRadius: '8px',
                    background: 'hsl(38 92% 50% / 0.08)',
                    border: '1px solid hsl(38 92% 50% / 0.25)',
                  }}
                >
                  <input
                    type="checkbox"
                    checked={reagendar}
                    onChange={(e) => setReagendar(e.target.checked)}
                    style={{ marginTop: 2 }}
                  />
                  <span>
                    {concordar(
                      `Esta etapa estava prevista para ${prevista.split('-').reverse().join('/')}. Reagendar as ${etapasSeguintes.length} etapa(s) seguinte(s) mantendo os intervalos do protocolo.`
                    )}
                  </span>
                </label>
              )}
            </div>

            {/* Inseminação: touro, partida e inseminador */}
            {isIA && (
              <div className="form-section" style={{ marginTop: '12px' }}>
                <div className="tauze-input-grid grid-col-2" style={{ gap: '12px' }}>
                  <div className="tauze-field-group">
                    <label className="tauze-label" htmlFor="ia-semen">
                      Sêmen do estoque (1 dose por matriz)
                    </label>
                    <select
                      id="ia-semen"
                      className="tauze-input"
                      value={ia.semen_produto_id ?? ''}
                      onChange={(e) => updIa({ semen_produto_id: e.target.value })}
                    >
                      <option value="">Sem baixa de estoque</option>
                      {semens.map((s) => (
                        <option key={s.id} value={s.id}>
                          {s.nome}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label" htmlFor="ia-deposito">
                      Depósito do sêmen
                    </label>
                    <select
                      id="ia-deposito"
                      className="tauze-input"
                      value={ia.deposito_id ?? ''}
                      onChange={(e) => updIa({ deposito_id: e.target.value })}
                    >
                      <option value="">Depósito...</option>
                      {depositosIa.map((d) => (
                        <option key={d.id} value={d.id}>
                          {d.nome}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label" htmlFor="ia-touro-cadastrado">
                      Touro cadastrado
                    </label>
                    <select
                      id="ia-touro-cadastrado"
                      className="tauze-input"
                      value={ia.touro_animal_id ?? ''}
                      onChange={(e) =>
                        updIa({
                          touro_animal_id: e.target.value,
                          touro: touros.find((t) => t.id === e.target.value)?.brinco ?? ia.touro,
                        })
                      }
                    >
                      <option value="">Não está no rebanho</option>
                      {touros.map((t) => (
                        <option key={t.id} value={t.id}>
                          {t.brinco}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label" htmlFor="ia-touro">
                      Touro / sêmen
                    </label>
                    <input
                      id="ia-touro"
                      className="tauze-input"
                      maxLength={80}
                      placeholder="Nome ou registro do touro"
                      value={ia.touro ?? ''}
                      onChange={(e) => updIa({ touro: e.target.value })}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label" htmlFor="ia-partida">
                      Partida do sêmen
                    </label>
                    <input
                      id="ia-partida"
                      className="tauze-input"
                      maxLength={60}
                      placeholder="Ex.: P-998"
                      value={ia.partida ?? ''}
                      onChange={(e) => updIa({ partida: e.target.value })}
                    />
                  </div>
                  <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                    <label className="tauze-label" htmlFor="ia-tecnico">
                      Inseminador
                    </label>
                    <input
                      id="ia-tecnico"
                      className="tauze-input"
                      maxLength={80}
                      placeholder={protocolo?.tecnico_resp || 'Quem inseminou'}
                      value={ia.tecnico ?? ''}
                      onChange={(e) => updIa({ tecnico: e.target.value })}
                    />
                  </div>
                </div>
                <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                  Vale para todas as matrizes inseminadas nesta etapa; use "Outro sêmen" na matriz
                  que foi diferente. O touro informado vira o pai do bezerro no parto.
                </span>
              </div>
            )}

            {/* Diagnóstico: método, técnico e atalhos de preenchimento */}
            {isDiag && (
              <div className="form-section" style={{ marginTop: '12px' }}>
                <div className="tauze-input-grid grid-col-2" style={{ gap: '12px' }}>
                  <div className="tauze-field-group">
                    <label className="tauze-label" htmlFor="diag-metodo">
                      Método
                    </label>
                    <select
                      id="diag-metodo"
                      className="tauze-input"
                      value={metodo}
                      onChange={(e) => setMetodo(e.target.value)}
                    >
                      {METODOS.map((m) => (
                        <option key={m} value={m}>
                          {m}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label" htmlFor="diag-tecnico">
                      Quem tocou
                    </label>
                    <input
                      id="diag-tecnico"
                      className="tauze-input"
                      maxLength={80}
                      placeholder={protocolo?.tecnico_resp || 'Veterinário ou técnico'}
                      value={tecnicoDiag}
                      onChange={(e) => setTecnicoDiag(e.target.value)}
                    />
                  </div>
                </div>
                <div
                  style={{
                    display: 'flex',
                    gap: '8px',
                    flexWrap: 'wrap',
                    alignItems: 'center',
                    marginTop: '10px',
                  }}
                >
                  <button
                    type="button"
                    className="secondary-btn"
                    onClick={() => marcarRestantes('Prenha')}
                  >
                    Restantes prenhas
                  </button>
                  <button
                    type="button"
                    className="secondary-btn"
                    onClick={() => marcarRestantes('Vazia')}
                  >
                    Restantes vazias
                  </button>
                  <CampoNumero
                    casas={0}
                    min={25}
                    max={300}
                    className="tauze-input"
                    style={{ width: 90 }}
                    aria-label="Dias de gestação para todas as prenhas sem idade"
                    placeholder="Dias"
                    value={idadePadrao}
                    onChange={(e) => setIdadePadrao(e.target.value)}
                  />
                  <button
                    type="button"
                    className="secondary-btn"
                    disabled={!idadePadrao}
                    onClick={aplicarIdadePadrao}
                  >
                    Usar nas prenhas sem idade
                  </button>
                </div>
                <p style={{ fontSize: '12px', color: 'hsl(var(--text-muted))', margin: '8px 0 0' }}>
                  Os dias de gestação definem a previsão de parto e separam a prenhez de IATF da de
                  touro. Com IATF ou monta lançada, pode deixar em branco.
                  {etapa.encerra_prenhas && ' As prenhas encerram o protocolo nesta etapa.'}
                </p>
              </div>
            )}

            {/* Fármacos aplicados (baixa de estoque, custo e carência) */}
            {isFarmaco && (
              <div className="form-section" style={{ marginTop: '12px' }}>
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'space-between',
                    marginBottom: '8px',
                  }}
                >
                  <div
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      gap: '6px',
                      fontWeight: 800,
                      fontSize: '12px',
                    }}
                  >
                    <Syringe size={14} /> Fármacos aplicados
                  </div>
                  <button
                    type="button"
                    className="glass-btn secondary"
                    style={{ padding: '4px 10px', fontSize: '11px' }}
                    onClick={() => setFarmacos((prev) => [...prev, novoFarmaco()])}
                  >
                    <Plus size={12} /> Adicionar
                  </button>
                </div>
                <p style={{ fontSize: '11px', color: 'hsl(var(--text-muted))', margin: '0 0 8px' }}>
                  Cada animal aplicado gera o manejo sanitário com baixa de estoque, custo e
                  carência do produto.
                </p>
                <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
                  {farmacos.map((f) => {
                    const p = produtoPorId.get(f.produtoId);
                    return (
                      <div
                        key={f.key}
                        style={{
                          display: 'grid',
                          gridTemplateColumns: '1.6fr 70px 90px 1.2fr 28px',
                          gap: '6px',
                          alignItems: 'center',
                        }}
                      >
                        <div style={{ display: 'flex', flexDirection: 'column', gap: '4px' }}>
                          <select
                            className="form-input"
                            value={f.produtoId}
                            onChange={(e) => escolherProduto(f.key, e.target.value)}
                          >
                            <option value="">Produto do estoque...</option>
                            {produtos.map((pr) => (
                              <option key={pr.id} value={pr.id}>
                                {pr.nome}
                              </option>
                            ))}
                            <option value={PRODUTO_LIVRE}>Outro — sem baixa de estoque</option>
                          </select>
                          {f.produtoId === PRODUTO_LIVRE && (
                            <input
                              type="text"
                              className="form-input"
                              placeholder="Nome do fármaco"
                              value={f.nome}
                              onChange={(e) => updFarmaco(f.key, { nome: e.target.value })}
                            />
                          )}
                        </div>
                        <input
                          type="text"
                          className="form-input"
                          placeholder="Dose"
                          value={f.dose}
                          onChange={(e) => updFarmaco(f.key, { dose: e.target.value })}
                          style={{ textAlign: 'center' }}
                        />
                        <select
                          className="form-input"
                          value={f.unidade}
                          onChange={(e) => updFarmaco(f.key, { unidade: e.target.value })}
                        >
                          {UNIDADES.map((u) => (
                            <option key={u} value={u}>
                              {u}
                            </option>
                          ))}
                        </select>
                        <select
                          className="form-input"
                          value={f.depositoId}
                          disabled={!p?.is_storable}
                          title={
                            p?.is_storable ? 'Depósito da baixa de estoque' : 'Sem baixa de estoque'
                          }
                          onChange={(e) => updFarmaco(f.key, { depositoId: e.target.value })}
                        >
                          <option value="">{p?.is_storable ? 'Depósito...' : '—'}</option>
                          {depositos.map((d) => (
                            <option key={d.id} value={d.id}>
                              {d.nome}
                            </option>
                          ))}
                        </select>
                        <button
                          type="button"
                          title="Remover"
                          onClick={() => setFarmacos((prev) => prev.filter((x) => x.key !== f.key))}
                          style={{
                            background: 'none',
                            border: 'none',
                            cursor: 'pointer',
                            color: 'hsl(0 84% 55%)',
                          }}
                        >
                          <Trash2 size={14} />
                        </button>
                      </div>
                    );
                  })}
                </div>
              </div>
            )}

            {bloqueio && aplicados.length + pulados.length > 0 && (
              <div
                style={{
                  display: 'flex',
                  gap: '8px',
                  alignItems: 'center',
                  margin: '12px 0',
                  padding: '8px 12px',
                  borderRadius: '8px',
                  fontSize: '12px',
                  background: 'hsl(0 84% 55% / 0.08)',
                  border: '1px solid hsl(0 84% 55% / 0.25)',
                  color: 'hsl(0 84% 45%)',
                }}
              >
                <AlertTriangle size={14} /> {bloqueio}
              </div>
            )}

            {/* Resumo */}
            <div
              style={{
                display: 'flex',
                gap: '12px',
                marginBottom: '16px',
                fontSize: '12px',
                fontWeight: 700,
              }}
            >
              <span style={{ color: 'hsl(142 71% 45%)' }}>
                {quantos(aplicados.length, 'aplicado', 'aplicados')}
              </span>
              <span style={{ color: 'hsl(38 92% 45%)' }}>
                ↷ {quantos(pulados.length, 'pulado', 'pulados')}
              </span>
              <div style={{ marginLeft: 'auto', display: 'flex', gap: '8px' }}>
                <button
                  onClick={marcarTodos}
                  style={{
                    fontSize: '11px',
                    color: 'hsl(var(--text-muted))',
                    textDecoration: 'underline',
                    background: 'none',
                    border: 'none',
                    cursor: 'pointer',
                  }}
                >
                  Marcar Todos
                </button>
                <button
                  onClick={desmarcarTodos}
                  style={{
                    fontSize: '11px',
                    color: 'hsl(var(--text-muted))',
                    textDecoration: 'underline',
                    background: 'none',
                    border: 'none',
                    cursor: 'pointer',
                  }}
                >
                  Desmarcar Todos
                </button>
              </div>
            </div>
            {etapa.obrigatorio !== false && pulados.length > 0 && (
              <p style={{ fontSize: '11px', color: 'hsl(38 92% 40%)', margin: '-8px 0 12px' }}>
                Animal pulado numa etapa obrigatória sai do protocolo e não recebe as etapas
                seguintes.
              </p>
            )}

            {publico !== 'TODAS' && (
              <p style={{ fontSize: '12px', color: 'hsl(var(--text-muted))', margin: '0 0 12px' }}>
                Etapa só para {publico === 'VAZIAS' ? 'vazias' : 'prenhas'}.
                {encerradas > 0 &&
                  concordar(` ${encerradas} prenha(s) encerrada(s) no diagnóstico.`)}
                {animaisAtivos.length === 0 &&
                  ' Nenhuma matriz se encaixa; confirme para seguir com o protocolo.'}
              </p>
            )}

            {/* Lista de animais */}
            <div style={{ display: 'flex', flexDirection: 'column', gap: '4px' }}>
              {animaisAtivos.map((pa: any) => {
                const animal = pa.animais;
                const st = getStatus(pa.animal_id);
                const isPulado = st.status === 'pulado';
                return (
                  <div
                    key={pa.id}
                    style={{
                      display: 'flex',
                      flexWrap: 'wrap',
                      alignItems: 'center',
                      gap: '10px',
                      padding: '8px 12px',
                      borderRadius: '10px',
                      background: isPulado ? 'hsl(38 92% 50% / 0.08)' : 'hsl(142 71% 45% / 0.06)',
                      border: `1px solid ${isPulado ? 'hsl(38 92% 50% / 0.25)' : 'hsl(142 71% 45% / 0.2)'}`,
                      transition: 'all 0.2s',
                    }}
                  >
                    {/* Toggle */}
                    <button
                      onClick={() => toggleAnimal(pa.animal_id)}
                      style={{
                        width: 24,
                        height: 24,
                        borderRadius: '6px',
                        background: isPulado ? 'hsl(38 92% 50%)' : 'hsl(142 71% 45%)',
                        border: 'none',
                        cursor: 'pointer',
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'center',
                        flexShrink: 0,
                      }}
                    >
                      {isPulado ? (
                        <Minus size={12} color="white" />
                      ) : (
                        <Check size={12} color="white" />
                      )}
                    </button>

                    {/* Info */}
                    <div style={{ flex: 1 }}>
                      <span style={{ fontWeight: 800, fontSize: '13px' }}>
                        #{animal?.brinco || '?'}
                      </span>
                      <span
                        style={{
                          fontSize: '11px',
                          color: 'hsl(var(--text-muted))',
                          marginLeft: '6px',
                        }}
                      >
                        {animal?.categoria}
                      </span>
                    </div>

                    {/* Resultado do diagnóstico */}
                    {isDiag && !isPulado && (
                      <>
                        {diagDe(pa.animal_id).resultado === 'Prenha' && (
                          <CampoNumero
                            casas={0}
                            min={25}
                            max={300}
                            className="form-input"
                            style={{ padding: '2px 8px', fontSize: '12px', height: 30, width: 110 }}
                            aria-label={`Dias de gestação da ${animal?.brinco}`}
                            placeholder={coberturas[pa.animal_id] ? 'Dias' : 'Dias *'}
                            title={
                              coberturas[pa.animal_id]
                                ? `Em branco usa a cobertura de ${formatDateBR(coberturas[pa.animal_id])}`
                                : 'Obrigatório: sem IATF ou monta lançada'
                            }
                            value={diagDe(pa.animal_id).dias}
                            onChange={(e) => updDiag(pa.animal_id, { dias: e.target.value })}
                          />
                        )}
                        <select
                          className="form-input"
                          style={{ padding: '2px 8px', fontSize: '12px', height: 30, width: 120 }}
                          aria-label={`Resultado da ${animal?.brinco}`}
                          value={diagDe(pa.animal_id).resultado}
                          onChange={(e) =>
                            updDiag(pa.animal_id, { resultado: e.target.value as Resultado | '' })
                          }
                        >
                          <option value="">Resultado...</option>
                          <option value="Prenha">Prenha</option>
                          <option value="Vazia">Vazia</option>
                          <option value="Duvidosa">Duvidosa</option>
                        </select>
                      </>
                    )}

                    {isIA && !isPulado && (
                      <button
                        type="button"
                        className="secondary-btn"
                        style={{ padding: '2px 8px', fontSize: '11px' }}
                        aria-expanded={!!excecoesIa[pa.animal_id]}
                        onClick={() => alternarExcecao(pa.animal_id)}
                      >
                        {excecoesIa[pa.animal_id] ? 'Usar o padrão' : 'Outro sêmen'}
                      </button>
                    )}
                    {isIA && !isPulado && excecoesIa[pa.animal_id] && (
                      <div
                        style={{
                          flexBasis: '100%',
                          display: 'grid',
                          gridTemplateColumns: 'repeat(auto-fit, minmax(130px, 1fr))',
                          gap: '6px',
                        }}
                      >
                        <select
                          className="form-input"
                          aria-label={`Sêmen da ${animal?.brinco}`}
                          value={excecoesIa[pa.animal_id]?.semen_produto_id ?? ''}
                          onChange={(e) =>
                            updExcecao(pa.animal_id, { semen_produto_id: e.target.value })
                          }
                        >
                          <option value="">Sêmen: igual ao padrão</option>
                          {semens.map((s) => (
                            <option key={s.id} value={s.id}>
                              {s.nome}
                            </option>
                          ))}
                        </select>
                        <select
                          className="form-input"
                          aria-label={`Depósito da ${animal?.brinco}`}
                          value={excecoesIa[pa.animal_id]?.deposito_id ?? ''}
                          onChange={(e) =>
                            updExcecao(pa.animal_id, { deposito_id: e.target.value })
                          }
                        >
                          <option value="">Depósito: igual ao padrão</option>
                          {depositosIa.map((d) => (
                            <option key={d.id} value={d.id}>
                              {d.nome}
                            </option>
                          ))}
                        </select>
                        <select
                          className="form-input"
                          aria-label={`Touro da ${animal?.brinco}`}
                          value={excecoesIa[pa.animal_id]?.touro_animal_id ?? ''}
                          onChange={(e) =>
                            updExcecao(pa.animal_id, {
                              touro_animal_id: e.target.value,
                              touro: touros.find((t) => t.id === e.target.value)?.brinco ?? '',
                            })
                          }
                        >
                          <option value="">Touro: igual ao padrão</option>
                          {touros.map((t) => (
                            <option key={t.id} value={t.id}>
                              {t.brinco}
                            </option>
                          ))}
                        </select>
                        <input
                          className="form-input"
                          maxLength={60}
                          placeholder="Partida"
                          aria-label={`Partida da ${animal?.brinco}`}
                          value={excecoesIa[pa.animal_id]?.partida ?? ''}
                          onChange={(e) => updExcecao(pa.animal_id, { partida: e.target.value })}
                        />
                      </div>
                    )}

                    {/* Motivo se pulado */}
                    {isPulado && (
                      <div style={{ position: 'relative' }}>
                        <select
                          className="form-input"
                          style={{
                            padding: '2px 8px',
                            fontSize: '11px',
                            height: '28px',
                            minWidth: '110px',
                          }}
                          value={st.motivo || ''}
                          onChange={(e) => setMotivo(pa.animal_id, e.target.value)}
                        >
                          <option value="">Motivo...</option>
                          {MOTIVOS_PULO.map((m) => (
                            <option key={m} value={m}>
                              {m}
                            </option>
                          ))}
                        </select>
                      </div>
                    )}
                  </div>
                );
              })}
            </div>
          </div>

          {/* Footer */}
          <div className="tauze-sidebar-footer">
            <button className="glass-btn secondary" style={{ flex: 1 }} onClick={onClose}>
              Cancelar
            </button>
            <button
              className="primary-btn"
              style={{ flex: 1 }}
              disabled={executeMutation.isPending || !!bloqueio}
              onClick={() => executeMutation.mutate(false)}
            >
              {executeMutation.isPending
                ? 'Salvando...'
                : `CONFIRMAR (${quantos(aplicados.length, 'animal', 'animais')})`}
            </button>
          </div>
        </motion.div>
      </div>
    </AnimatePresence>,
    document.body
  );
};
