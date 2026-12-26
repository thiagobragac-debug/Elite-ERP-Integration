import { concordar, quantos } from '../../../lib/concordar';
import React, { useState, useEffect, useMemo } from 'react';
import { CampoTecnico } from '../../../components/Forms/CampoTecnico';
import {
  ClipboardCheck,
  Layers,
  Calendar,
  CheckCircle2,
  Users,
  Activity,
  Hash,
  AlertTriangle,
  CalendarDays,
  Target,
  X,
  Plus,
  Syringe,
} from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';
import {
  AsyncSearchableSelect,
  type Option,
} from '../../../components/Forms/AsyncSearchableSelect';
import { DateInput } from '../../../components/Form/DateInput';
import toast from 'react-hot-toast';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { useParametrosPecuaria } from '../../../hooks/useParametrosPecuaria';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { getTodayStr, formatDateBR, hojeBrasilia } from '../../../utils/date';
import { fetchAllRows, chunk } from '../../../utils/supabasePaging';
import { criasParaEnvio, erroDasCrias, novaCria } from './CriasDoParto';
import { eccValido } from '../../../utils/curral';
import { FILTRO_CATEGORIA_TOURO } from '../../../utils/reproducao';
import { regrasDoAnimal, soDaEspecie, palavraDoPapel } from '../../../constants/especies';
import { STATUS_REBANHO_VIVO } from '../../../utils/animalUtils';
import { addDaysISO } from '../../../utils/zootecnia';
import { erroProdutosDoLote, produtosDoLote, type ItemDoLote } from '../../../utils/estoqueRepro';
import { useEstoqueRepro } from './useEstoqueRepro';
import { CampoNumero } from '../../../components/Form/CampoNumero';

const LOTE_ALERTA = '__alerta__';

interface BatchReproModalProps {
  isOpen: boolean;
  onClose: () => void;
  /** Devolve quantas matrizes foram gravadas (pode ser menos que o enviado). */
  onBatchSubmit: (data: any) => void | Promise<number | void>;
  activeFarmId: string;
  tenantId: string;
  /** REP-17: matrizes vindas de um grupo de alerta (pula a escolha do lote). */
  animaisAlerta?: { ids: string[]; tipo: string; rotulo: string } | null;
}

/** sexo_permitido vem como FEMEA/MACHO/MISTO (às vezes com acento); sem valor = aceita. */
function loteAceitaFemeas(sexoPermitido?: string | null): boolean {
  const s = String(sexoPermitido ?? '')
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .toUpperCase();
  return s !== 'MACHO';
}

/** Cobertura em fêmea abaixo da idade mínima da fazenda: nem aparece na lista (o servidor recusaria). */
function abaixoDaIdade(animal: any, tipo: string, minimoMeses: number): boolean {
  if ((tipo !== 'IATF' && tipo !== 'Monta') || !animal.data_nascimento || !(minimoMeses > 0)) {
    return false;
  }
  const limite = new Date(`${animal.data_nascimento}T12:00:00`);
  limite.setMonth(limite.getMonth() + minimoMeses);
  return limite > new Date(`${hojeBrasilia()}T12:00:00`);
}

/**
 * Motivo pelo qual a matriz NÃO deve entrar por padrão no manejo. Só vale para
 * rodadas de cobertura (IATF/Monta): fêmea prenha, ou parida há menos que o
 * período de espera. "Lactação" por si só NÃO impede — em corte, a vaca com
 * bezerro ao pé é exatamente a que se insemina na estação seguinte.
 */
function motivoInelegivel(animal: any, tipo: string, esperaPosPartoDias: number): string | null {
  if (tipo !== 'IATF' && tipo !== 'Monta') {
    return null;
  }
  if (animal.fase_atual === 'Prenha') {
    return 'Prenha';
  }
  if (animal.diasPosParto != null && animal.diasPosParto < esperaPosPartoDias) {
    return `Parto há ${animal.diasPosParto} d (< ${esperaPosPartoDias})`;
  }
  return null;
}

export const BatchReproModal: React.FC<BatchReproModalProps> = ({
  isOpen,
  onClose,
  onBatchSubmit,
  activeFarmId,
  tenantId,
  animaisAlerta,
}) => {
  const { applyFarmFilter, especieId } = useFarmFilter();
  const peloNome = !!regrasDoAnimal(especieId)?.identificaPeloNome;
  const macho = palavraDoPapel('reprodutor', especieId).replace(/^./, (l) => l.toUpperCase());
  // REP-13: o prazo é o configurado da fazenda (o servidor usa o mesmo), não um número fixo na tela.
  const { diasMinimosPosParto, diasGestacao, idadeMinimaCoberturaMeses } = useParametrosPecuaria();
  // BOV-B-02: uma dose de sêmen e os fármacos aplicados, por matriz, com baixa no estoque.
  const [semen, setSemen] = useState({ produtoId: '', depositoId: '' });
  const [itens, setItens] = useState<ItemDoLote[]>([]);
  const estoque = useEstoqueRepro(tenantId, activeFarmId, isOpen);
  const updItem = (indice: number, patch: Partial<ItemDoLote>) =>
    setItens((prev) => prev.map((item, i) => (i === indice ? { ...item, ...patch } : item)));
  const [lots, setLots] = useState<any[]>([]);
  const [selectedLotId, setSelectedLotId] = useState('');
  const [eventType, setEventType] = useState('IATF');
  const [eventDate, setEventDate] = useState(() => hojeBrasilia());

  // Mutantes
  const [protocolo, setProtocolo] = useState(''); // sem padrão fixo: 'Ovsynch' é protocolo de leite e pode nem existir
  const [periodoSecagem, setPeriodoSecagem] = useState('60');
  const [totalLancado, setTotalLancado] = useState(0);
  const [touro, setTouro] = useState('');
  const [partida, setPartida] = useState('');
  const [metodoCobertura, setMetodoCobertura] = useState('');
  const [touros, setTouros] = useState<Array<{ id: string; brinco: string }>>([]);
  // Touros cadastrados: ligam o evento ao animal (mesma lista do lançamento individual).
  useEffect(() => {
    if (!isOpen || !tenantId) {
      return;
    }
    let cancelado = false;
    let q = supabase
      .from('animais')
      .select('id, brinco')
      .eq('tenant_id', tenantId)
      .eq('sexo', 'M')
      .or(FILTRO_CATEGORIA_TOURO)
      .in('status', [...STATUS_REBANHO_VIVO])
      .is('deleted_at', null);
    if (activeFarmId) {
      q = q.eq('fazenda_id', activeFarmId);
    }
    q = soDaEspecie(q, especieId);
    void q
      .order('brinco')
      .limit(100)
      .then(
        ({ data }) => {
          if (!cancelado) {
            setTouros((data as Array<{ id: string; brinco: string }>) || []);
          }
        },
        () => undefined
      );
    return () => {
      cancelado = true;
    };
  }, [isOpen, tenantId, activeFarmId, especieId]);
  const [inseminador, setInseminador] = useState('');
  const [metodo, setMetodo] = useState('Ultrassonografia');
  const [cadastrarCrias, setCadastrarCrias] = useState(true);

  // REP-22: leitura de brinco no tronco (acha a matriz, marca e leva o cursor ao resultado).
  const [leitura, setLeitura] = useState('');
  const [lidos, setLidos] = useState<Set<string>>(() => new Set());
  const [leituraMsg, setLeituraMsg] = useState('');

  const [loading, setLoading] = useState(false);
  const [step, setStep] = useState(1);
  const [lotAnimalCount, setLotAnimalCount] = useState(0);

  const fetchLots = async () => {
    // Buscar todos os lotes da fazenda e filtrar no frontend para evitar problemas com nulos no Supabase
    const { data } = await soDaEspecie(
      applyFarmFilter(supabase.from('lotes').select('id, nome, sexo_permitido, status')),
      especieId
    );

    if (data) {
      // sexo_permitido é gravado como FEMEA/MACHO/MISTO (sem acento, caixa alta);
      // a lista antiga comparava 'Fêmea' e excluía todo lote de fêmeas.
      const activeLots = data.filter(
        (lot: { status?: string | null; sexo_permitido?: string | null }) =>
          (lot.status === 'ATIVO' || !lot.status) && loteAceitaFemeas(lot.sexo_permitido)
      );
      setLots(activeLots);
    }
  };

  const [lotAnimals, setLotAnimals] = useState<any[]>([]);

  const loadProtocolos = async (inputValue: string): Promise<Option[]> => {
    if (!tenantId) {
      return [];
    }
    let q = supabase
      .from('protocolos_reprodutivos')
      .select('id, nome')
      .eq('tenant_id', tenantId)
      .eq('status', 'ativo')
      .order('nome')
      .limit(20);
    if (inputValue) {
      q = q.ilike('nome', `%${inputValue}%`);
    }
    const { data } = await q;
    return (data || []).map((p) => ({ value: p.nome, label: p.nome }));
  };

  const handleLotSelect = async (lotId: string, ids?: string[], tipoInicial?: string) => {
    setSelectedLotId(lotId);
    setLotAnimals([]);
    // Só fêmeas vivas e não excluídas; sem .limit() o PostgREST cortaria em 1000 linhas.
    let data: any[];
    try {
      data = ids
        ? (
            await Promise.all(
              chunk(ids, 150).map(
                (parte) =>
                  supabase
                    .from('animais')
                    .select(
                      'id, brinco, raca, especie_id, categoria, fase_atual, aptidao_id, data_nascimento'
                    )
                    .in('id', parte)
                    .eq('sexo', 'F')
                    .eq('tenant_id', tenantId)
                    .is('deleted_at', null)
                    .ilike('status', 'ativo') as any
              )
            )
          ).flatMap((r: any) => r.data || [])
        : await fetchAllRows<any>(
            (from, to) =>
              supabase
                .from('animais')
                .select(
                  'id, brinco, raca, especie_id, categoria, fase_atual, aptidao_id, data_nascimento'
                )
                .eq('lote_id', lotId)
                .ilike('status', 'ativo')
                .eq('sexo', 'F')
                .eq('tenant_id', tenantId)
                .is('deleted_at', null)
                .order('brinco')
                .order('id')
                .range(from, to) as any
          );
    } catch (err: any) {
      toast.error(`Erro ao carregar as matrizes do lote: ${err.message}`);
      return;
    }
    setLotAnimalCount(data.length);
    setLidos(new Set());
    setLeituraMsg('');
    {
      // Último parto de cada matriz: define o período de espera pós-parto.
      const ultimoParto = new Map<string, string>();
      // .in() com centenas de ids estoura o limite da URL: consulta em blocos.
      for (const ids of chunk(
        data.map((a: any) => a.id),
        150
      )) {
        const { data: partos, error: partosErr } = await supabase
          .from('eventos_reprodutivos')
          .select('animal_id, data_evento')
          .eq('tenant_id', tenantId)
          .eq('tipo_evento', 'Parto')
          .is('deleted_at', null)
          .in('animal_id', ids)
          .order('data_evento', { ascending: false });
        if (partosErr) {
          toast.error(`Erro ao carregar os partos anteriores: ${partosErr.message}`);
          return;
        }
        for (const p of partos || []) {
          const atual = ultimoParto.get(p.animal_id);
          if (!atual || p.data_evento > atual) {
            ultimoParto.set(p.animal_id, p.data_evento);
          }
        }
      }
      const base = data.map((animal: any) => {
        const dp = ultimoParto.get(animal.id);
        return {
          ...animal,
          diasPosParto: dp
            ? Math.round(
                (new Date(`${getTodayStr()}T12:00:00`).getTime() -
                  new Date(`${dp}T12:00:00`).getTime()) /
                  86400000
              )
            : null,
          // REP-02: sem resultado marcado. Vindo "Prenha", salvar sem revisar deixava o lote inteiro prenhe.
          diagnostico: '',
          dias_gestacao: '',
          condicao_parto: 'Normal',
          cria: novaCria(),
        };
      });
      setLotAnimals(
        base.map((a) => ({
          ...a,
          selected: !motivoInelegivel(a, tipoInicial ?? eventType, diasMinimosPosParto),
        }))
      );
    }
  };

  useEffect(() => {
    if (isOpen) {
      queueMicrotask(() => {
        setSemen({ produtoId: '', depositoId: '' });
        setItens([]);
        fetchLots();
        if (animaisAlerta && animaisAlerta.ids.length > 0) {
          setEventType(animaisAlerta.tipo);
          setSelectedLotId(LOTE_ALERTA);
          void handleLotSelect(LOTE_ALERTA, animaisAlerta.ids, animaisAlerta.tipo);
          setStep(2);
        } else {
          setStep(1);
          setSelectedLotId('');
        }
      });
    }
  }, [isOpen]);

  // Elegibilidade depende do TIPO de manejo, que o usuário escolhe na etapa 2 —
  // por isso é recalculada quando o tipo muda (antes ficava fixa pelo valor
  // padrão "IATF" no momento de escolher o lote).
  const [prevEventType, setPrevEventType] = useState(eventType);
  if (prevEventType !== eventType) {
    setPrevEventType(eventType);
    setLotAnimals((prev) =>
      prev.length === 0
        ? prev
        : prev.map((a) => ({
            ...a,
            selected: !motivoInelegivel(a, eventType, diasMinimosPosParto),
          }))
    );
  }

  const lerBrinco = () => {
    const codigo = leitura.trim().toLowerCase();
    if (!codigo) {
      return;
    }
    const achada = lotAnimals.find((a) => String(a.brinco ?? '').toLowerCase() === codigo);
    setLeitura('');
    if (!achada) {
      setLeituraMsg(`Brinco ${leitura.trim()} não está nesta lista.`);
      return;
    }
    setLeituraMsg('');
    setLidos((prev) => new Set(prev).add(achada.id));
    setLotAnimals((prev) => prev.map((a) => (a.id === achada.id ? { ...a, selected: true } : a)));
    setTimeout(() => {
      const alvo = document.querySelector<HTMLElement>(`[data-repro-foco="${achada.id}"]`);
      alvo?.scrollIntoView({ block: 'nearest' });
      alvo?.focus();
    }, 50);
  };

  const proximoCampo = (e: React.KeyboardEvent, animalId: string, destino: 'ecc' | 'leitura') => {
    if (e.key !== 'Enter') {
      return;
    }
    e.preventDefault();
    const alvo =
      destino === 'ecc'
        ? document.querySelector<HTMLElement>(`[data-repro-ecc="${animalId}"]`)
        : document.querySelector<HTMLElement>('[data-repro-leitura]');
    alvo?.focus();
  };

  const handleSubmit = async () => {
    if (!selectedLotId) {
      return;
    }

    const selectedAnimals = lotAnimals.filter(
      (a) => a.selected && !abaixoDaIdade(a, eventType, idadeMinimaCoberturaMeses)
    );
    if (selectedAnimals.length === 0) {
      toast.error('Nenhuma matriz selecionada para o lote.');
      return;
    }

    if (eventDate > getTodayStr()) {
      toast.error('Não é possível lançar em lote um evento com data futura.');
      return;
    }
    const eccInvalida = selectedAnimals.find(
      (a) => (eventType === 'Palpação' || eventType === 'IATF') && a.ecc && !eccValido(a.ecc)
    );
    if (eccInvalida) {
      toast.error(`ECC inválido para o brinco ${eccInvalida.brinco} (use 1 a 5).`);
      return;
    }
    if (eventType === 'Palpação') {
      const semResultado = selectedAnimals.filter((a) => !a.diagnostico);
      if (semResultado.length > 0) {
        const lista = semResultado
          .slice(0, 6)
          .map((a) => a.brinco)
          .join(', ');
        toast.error(
          concordar(
            `Falta o resultado de ${semResultado.length} matriz(es): ${lista}${semResultado.length > 6 ? '…' : ''}.`
          ),
          { duration: 8000 }
        );
        return;
      }
      const toqueMax = (a: any) => regrasDoAnimal(a.especie_id)?.toqueMaxDias ?? Infinity;
      const invalida = selectedAnimals.find(
        (a) =>
          a.diagnostico === 'Prenha' &&
          a.dias_gestacao !== '' &&
          (Number(a.dias_gestacao) < 1 || Number(a.dias_gestacao) > toqueMax(a))
      );
      if (invalida) {
        toast.error(
          `Dias de gestação inválidos para o brinco ${invalida.brinco} (1 a ${toqueMax(invalida)}).`
        );
        return;
      }
    }

    if (eventType === 'Parto') {
      const vivas = selectedAnimals.filter(
        (a) => a.condicao_parto !== 'Aborto' && a.condicao_parto !== 'Natimorto'
      );
      const erro = erroDasCrias(
        vivas.map((a) => a.cria),
        vivas[0]?.especie_id // um lote tem uma espécie só
      );
      if (erro) {
        toast.error(erro);
        return;
      }
    }

    const semenDoLote = eventType === 'IATF' ? semen : { produtoId: '', depositoId: '' };
    const itensDoLote = eventType === 'Parto' ? [] : itens;
    const erroEstoque = erroProdutosDoLote(
      [...(semenDoLote.produtoId ? [{ ...semenDoLote, quantidade: '1' }] : []), ...itensDoLote],
      [...estoque.semens, ...estoque.farmacos]
    );
    if (erroEstoque) {
      toast.error(erroEstoque);
      return;
    }
    const produtos = produtosDoLote(semenDoLote, itensDoLote);
    // Previsão de parto pela raça, como no lançamento individual.
    const previsaoParto = (animal: any, cobertura: string | null) => {
      const gestacao = diasGestacao(animal.raca, animal.especie_id);
      return cobertura && gestacao ? addDaysISO(cobertura, gestacao) : null;
    };

    setLoading(true);

    try {
      let batchData: any[] = [];
      if (eventType === 'Palpação') {
        batchData = selectedAnimals.map((animal) => ({
          animal_id: animal.id,
          tipo_evento: eventType,
          data_evento: eventDate,
          resultado_diagnostico: animal.diagnostico,
          dias_gestacao: animal.dias_gestacao,
          metodo_diagnostico: metodo,
          data_parto_previsto:
            animal.diagnostico === 'Prenha' && animal.dias_gestacao
              ? previsaoParto(animal, addDaysISO(eventDate, -Number(animal.dias_gestacao)))
              : null,
          ecc: animal.ecc ? Number(animal.ecc) : undefined,
          tecnico: inseminador,
          status: 'completed',
          fazenda_id: activeFarmId,
          tenant_id: tenantId,
        }));
      } else if (eventType === 'Parto') {
        batchData = selectedAnimals.map((animal) => ({
          animal_id: animal.id,
          tipo_evento: eventType,
          data_evento: eventDate,
          resultado: animal.condicao_parto,
          crias:
            animal.condicao_parto === 'Aborto'
              ? undefined
              : criasParaEnvio([{ ...animal.cria, vivo: animal.condicao_parto !== 'Natimorto' }]),
          cadastrar_crias: cadastrarCrias,
          tecnico: inseminador,
          status: 'completed',
          fazenda_id: activeFarmId,
          tenant_id: tenantId,
        }));
      } else {
        batchData = selectedAnimals.map((animal) => ({
          animal_id: animal.id,
          tipo_evento: eventType,
          data_evento: eventDate,
          resultado: eventType === 'IATF' ? protocolo : '',
          touro: eventType === 'IATF' || eventType === 'Monta' ? touro : '',
          ...(eventType === 'IATF' || eventType === 'Monta'
            ? {
                partida_semen: partida.trim(),
                metodo_cobertura: metodoCobertura,
                touro_animal_id: touros.find((t) => t.brinco === touro)?.id,
                data_parto_previsto: previsaoParto(animal, eventDate),
                semen_produto_id: semenDoLote.produtoId || undefined,
              }
            : {}),
          ecc: eventType === 'IATF' && animal.ecc ? Number(animal.ecc) : undefined,
          periodo_secagem: eventType === 'Secagem' ? periodoSecagem : undefined,
          tecnico: inseminador,
          status: 'completed',
          fazenda_id: activeFarmId,
          tenant_id: tenantId,
        }));
      }

      if (produtos.length > 0) {
        batchData = batchData.map((d) => ({ ...d, produtos }));
      }

      if (batchData.length > 0) {
        const brincos = new Map(selectedAnimals.map((a) => [a.id, a.brinco]));
        const gravadas = await onBatchSubmit(
          batchData.map((d) => ({ ...d, brinco: brincos.get(d.animal_id) }))
        );
        setTotalLancado(typeof gravadas === 'number' ? gravadas : batchData.length);
        setStep(3);
      }
    } catch (error: any) {
      // O toast de erro já é exibido pela mutation da página; o modal permanece
      // na etapa 2 para o usuário tentar de novo (o lote é atômico: nada foi gravado).
      console.error(error);
    } finally {
      setLoading(false);
    }
  };

  const batchStats = useMemo(() => {
    let summary: string;
    let predictedDate = '';
    const lotName =
      selectedLotId === LOTE_ALERTA
        ? animaisAlerta?.rotulo || 'alerta'
        : lots.find((l) => l.id === selectedLotId)?.nome || 'Lote';

    const selectedCount = lotAnimals.filter(
      (a) => a.selected && !abaixoDaIdade(a, eventType, idadeMinimaCoberturaMeses)
    ).length;

    if (eventType === 'IATF') {
      summary = `Você está prestes a aplicar IATF${protocolo ? ` (${protocolo})` : ''} em ${quantos(selectedCount, 'matriz selecionada', 'matrizes selecionadas')} do ${lotName}${touro ? ` usando sêmen ${touro}` : ''}.`;
      // 'AAAA-MM-DD' como data local (new Date(eventDate) é UTC e recuava 1 dia)
      const prev = new Date(`${eventDate}T12:00:00`);
      prev.setDate(prev.getDate() + 30);
      predictedDate = `Diagnóstico (ultrassom) a partir de: ${formatDateBR(prev)}`;
    } else if (eventType === 'Palpação') {
      const marcadas = lotAnimals.filter(
        (a) => a.selected && !abaixoDaIdade(a, eventType, idadeMinimaCoberturaMeses)
      );
      const n = (r: string) => marcadas.filter((a) => a.diagnostico === r).length;
      summary = `Diagnóstico de ${quantos(selectedCount, 'matriz', 'matrizes')} do ${lotName}: ${quantos(n('Prenha'), 'prenha', 'prenhas')}, ${quantos(n('Vazia'), 'vazia', 'vazias')}, ${quantos(n('Duvidosa'), 'duvidosa', 'duvidosas')}${n('') > 0 ? ` e ${n('')} sem resultado` : ''}.`;
    } else {
      summary = `Você vai registrar ${eventType} em lote para ${quantos(selectedCount, 'matriz selecionada', 'matrizes selecionadas')} do ${lotName}.`;
    }

    return { summary, predictedDate };
  }, [eventType, eventDate, protocolo, touro, inseminador, lots, lotAnimals]);

  // Abaixo da idade mínima não entra em cobertura: sai da lista e vira um aviso só.
  const visiveis = lotAnimals.filter(
    (a) => !abaixoDaIdade(a, eventType, idadeMinimaCoberturaMeses)
  );
  const foraDaIdade = lotAnimals.filter((a) =>
    abaixoDaIdade(a, eventType, idadeMinimaCoberturaMeses)
  );

  return (
    <SidePanel
      size="large"
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={(e) => {
        e.preventDefault();
        if (step === 1) {
          setStep(2);
        } else if (step === 2) {
          handleSubmit();
        } else {
          onClose();
        }
      }}
      title="Lançamento em Lote"
      subtitle="Processamento em massa de eventos reprodutivos"
      icon={ClipboardCheck}
      submitLabel={
        step === 1
          ? selectedLotId
            ? `Configurar para ${quantos(lotAnimalCount, 'animal', 'animais')}`
            : 'Selecione um lote'
          : step === 2
            ? `Lançar para ${quantos(visiveis.filter((a) => a.selected).length, 'matriz selecionada', 'matrizes selecionadas')}`
            : 'Concluir e Fechar'
      }
      hideSubmit={step === 1 && !selectedLotId}
      loading={loading}
    >
      <div style={{ gridColumn: 'span 2' }}>
        <div style={{ display: 'flex', gap: '8px', marginBottom: '24px' }}>
          {[1, 2, 3].map((s) => (
            <div
              key={s}
              style={{
                flex: 1,
                height: '4px',
                borderRadius: '2px',
                background:
                  s === step
                    ? 'hsl(var(--brand))'
                    : s < step
                      ? 'hsl(var(--brand)/0.4)'
                      : 'hsl(var(--border))',
                transition: 'all 0.3s',
              }}
            />
          ))}
        </div>

        <AnimatePresence mode="wait">
          {step === 1 && (
            <motion.div
              key="step1"
              initial={{ opacity: 0, x: 10 }}
              animate={{ opacity: 1, x: 0 }}
              exit={{ opacity: 0, x: -10 }}
            >
              <label className="tauze-label" style={{ marginBottom: '16px', display: 'block' }}>
                Selecione o Lote de Matrizes
              </label>
              <div
                style={{
                  display: 'flex',
                  flexDirection: 'column',
                  gap: '8px',
                  maxHeight: '300px',
                  overflowY: 'auto',
                  paddingRight: '4px',
                }}
              >
                {lots.map((lot) => {
                  // Como já filtramos na query, isEligible sempre será true,
                  // mas vamos manter a lógica visual caso decidam mostrar os inelegíveis depois
                  const isEligible = loteAceitaFemeas(lot.sexo_permitido);
                  const isSelected = selectedLotId === lot.id;
                  return (
                    <button
                      key={lot.id}
                      type="button"
                      disabled={!isEligible}
                      style={{
                        padding: '16px',
                        borderRadius: '16px',
                        border: `1.5px solid ${isSelected ? 'hsl(var(--brand))' : 'hsl(var(--border))'}`,
                        background: isSelected ? 'hsl(var(--brand)/0.05)' : 'hsl(var(--bg-card))',
                        display: 'flex',
                        alignItems: 'center',
                        gap: '16px',
                        textAlign: 'left',
                        cursor: isEligible ? 'pointer' : 'not-allowed',
                        opacity: isEligible ? 1 : 0.5,
                      }}
                      onClick={() => isEligible && handleLotSelect(lot.id)}
                    >
                      <Layers
                        size={18}
                        style={{
                          color: isSelected ? 'hsl(var(--brand))' : 'hsl(var(--text-muted))',
                        }}
                      />
                      <div style={{ flex: 1 }}>
                        <div style={{ fontSize: '14px', fontWeight: 800 }}>{lot.nome}</div>
                        <div style={{ fontSize: '10px', fontWeight: 600, opacity: 0.6 }}>
                          {!isEligible
                            ? 'Lote de machos (não entra na reprodução)'
                            : 'Lote de matrizes'}
                        </div>
                      </div>
                      <div
                        style={{
                          width: '18px',
                          height: '18px',
                          borderRadius: '50%',
                          border: '2px solid hsl(var(--border))',
                          display: 'flex',
                          alignItems: 'center',
                          justifyContent: 'center',
                        }}
                      >
                        {selectedLotId === lot.id && (
                          <div
                            style={{
                              width: '8px',
                              height: '8px',
                              borderRadius: '50%',
                              background: 'hsl(var(--brand))',
                            }}
                          />
                        )}
                      </div>
                    </button>
                  );
                })}
              </div>
            </motion.div>
          )}

          {step === 2 && (
            <motion.div
              key="step2"
              initial={{ opacity: 0, x: 10 }}
              animate={{ opacity: 1, x: 0 }}
              exit={{ opacity: 0, x: -10 }}
            >
              <div
                style={{
                  padding: '16px',
                  background: 'hsl(var(--text-main))',
                  borderRadius: '16px',
                  color: 'hsl(var(--bg-main))',
                  display: 'flex',
                  alignItems: 'center',
                  gap: '12px',
                  marginBottom: '24px',
                }}
              >
                <Users size={18} />
                <div>
                  <div style={{ fontSize: '10px', fontWeight: 700, opacity: 0.7 }}>
                    Lote selecionado
                  </div>
                  <div style={{ fontSize: '13px', fontWeight: 800 }}>
                    {selectedLotId === LOTE_ALERTA
                      ? animaisAlerta?.rotulo
                      : lots.find((l) => l.id === selectedLotId)?.nome}{' '}
                    • {quantos(lotAnimalCount, 'matriz', 'matrizes')}
                  </div>
                </div>
              </div>

              <div className="form-grid">
                <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                  <label className="tauze-label">Tipo de Manejo Coletivo</label>
                  <div
                    style={{
                      display: 'grid',
                      gridTemplateColumns: 'repeat(auto-fit, minmax(90px, 1fr))',
                      gap: '8px',
                    }}
                  >
                    {[
                      'IATF',
                      'Monta',
                      'Palpação',
                      'Parto',
                      // Secagem é manejo de leite: só aparece se o lote tem vaca de leite.
                      ...(lotAnimals.some((a) => a.aptidao_id === 'leite') ? ['Secagem'] : []),
                    ].map((type) => (
                      <button
                        key={type}
                        type="button"
                        style={{
                          padding: '10px',
                          borderRadius: '10px',
                          border: `1px solid ${eventType === type ? 'hsl(var(--brand))' : 'hsl(var(--border))'}`,
                          background:
                            eventType === type ? 'hsl(var(--brand))' : 'hsl(var(--bg-card))',
                          color: eventType === type ? 'white' : 'hsl(var(--text-muted))',
                          fontSize: '11px',
                          fontWeight: 800,
                          cursor: 'pointer',
                        }}
                        onClick={() => {
                          setEventType(type);
                          setMetodoCobertura('');
                        }}
                      >
                        {type}
                      </button>
                    ))}
                  </div>
                </div>

                <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                  <label className="tauze-label">
                    <Calendar size={14} /> Data do Evento
                  </label>
                  <DateInput
                    type="date"
                    className="tauze-input"
                    value={eventDate}
                    onChange={(e) => setEventDate(e.target.value)}
                  />
                </div>

                {/* Mutantes IATF / Monta */}
                {(eventType === 'IATF' || eventType === 'Monta') && (
                  <>
                    {eventType === 'IATF' && (
                      <div className="tauze-field-group">
                        <label className="tauze-label">
                          <Activity size={14} /> Protocolo Hormonal (opcional)
                        </label>
                        <AsyncSearchableSelect
                          value={protocolo}
                          onChange={setProtocolo}
                          loadOptions={loadProtocolos}
                          defaultOptions={true}
                          placeholder="Busque o protocolo..."
                        />
                      </div>
                    )}
                    <div className="tauze-field-group">
                      <label className="tauze-label">
                        <Hash size={14} />{' '}
                        {eventType === 'IATF' ? `${macho} do sêmen` : `${macho} (reprodutor)`}
                      </label>
                      <input
                        className="tauze-input"
                        placeholder="Ex: Angus 123"
                        list="repro-lote-touros"
                        value={touro}
                        onChange={(e) => setTouro(e.target.value)}
                      />
                      <datalist id="repro-lote-touros">
                        {touros.map((t) => (
                          <option key={t.id} value={t.brinco} />
                        ))}
                      </datalist>
                    </div>
                    <div className="tauze-field-group">
                      <label className="tauze-label">Partida do sêmen</label>
                      <input
                        className="tauze-input"
                        aria-label="Partida do sêmen"
                        value={partida}
                        onChange={(e) => setPartida(e.target.value)}
                      />
                    </div>
                    <div className="tauze-field-group">
                      <label className="tauze-label">Método da cobertura</label>
                      <select
                        className="tauze-input"
                        aria-label="Método da cobertura"
                        value={metodoCobertura}
                        onChange={(e) => setMetodoCobertura(e.target.value)}
                      >
                        <option value="">
                          {eventType === 'IATF' ? 'IATF (padrão)' : 'Monta natural (padrão)'}
                        </option>
                        {(eventType === 'IATF'
                          ? [
                              ['IA', 'Inseminação por cio observado (IA)'],
                              ['IATF', 'IATF'],
                            ]
                          : [
                              ['MONTA_NATURAL', 'Monta natural'],
                              ['MONTA_CONTROLADA', 'Monta controlada'],
                            ]
                        ).map(([valor, rotulo]) => (
                          <option key={valor} value={valor}>
                            {rotulo}
                          </option>
                        ))}
                      </select>
                    </div>
                    <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                      <label className="tauze-label">
                        <Users size={14} /> Inseminador / Técnico
                      </label>
                      <CampoTecnico value={inseminador} onChange={setInseminador} />
                    </div>
                  </>
                )}

                {eventType === 'Secagem' && (
                  <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                    <label className="tauze-label">
                      <CalendarDays size={14} /> Período esperado de secagem (dias)
                    </label>
                    <CampoNumero
                      casas={0}
                      className="tauze-input"
                      min={1}
                      max={120}
                      value={periodoSecagem}
                      onChange={(e) => setPeriodoSecagem(e.target.value)}
                    />
                  </div>
                )}

                {/* TÉCNICO PARA PALPAÇÃO/PARTO/SECAGEM/MONTA */}
                {eventType !== 'IATF' && (
                  <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                    <label className="tauze-label">
                      <Users size={14} /> Técnico / Responsável
                    </label>
                    <CampoTecnico value={inseminador} onChange={setInseminador} />
                  </div>
                )}

                {eventType === 'Palpação' && (
                  <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                    <label className="tauze-label" htmlFor="lote-metodo">
                      Método do diagnóstico
                    </label>
                    <select
                      id="lote-metodo"
                      className="tauze-input"
                      value={metodo}
                      onChange={(e) => setMetodo(e.target.value)}
                    >
                      <option value="Ultrassonografia">Ultrassonografia</option>
                      <option value="Palpação Retal">Palpação retal</option>
                    </select>
                  </div>
                )}
                {eventType === 'Parto' && (
                  <label
                    style={{
                      gridColumn: 'span 2',
                      display: 'flex',
                      gap: 8,
                      alignItems: 'center',
                      fontSize: 13,
                    }}
                  >
                    <input
                      type="checkbox"
                      style={{ width: 16, height: 16, flex: 'none' }}
                      checked={cadastrarCrias}
                      onChange={(e) => setCadastrarCrias(e.target.checked)}
                    />
                    Cadastrar as crias no rebanho (sem brinco recebem um provisório). Parto de
                    gêmeos: lance pelo Novo registro.
                  </label>
                )}

                {eventType === 'IATF' && (
                  <>
                    <div className="tauze-field-group">
                      <label className="tauze-label" htmlFor="lote-semen">
                        Sêmen do estoque (1 dose por matriz)
                      </label>
                      <select
                        id="lote-semen"
                        className="tauze-input"
                        value={semen.produtoId}
                        onChange={(e) => {
                          setSemen({ ...semen, produtoId: e.target.value });
                          // o touro do evento vem do cadastro do sêmen, se ainda não foi informado
                          const escolhido = estoque.semens.find((s) => s.id === e.target.value);
                          if (escolhido && !touro.trim()) {
                            setTouro(escolhido.nome);
                          }
                        }}
                      >
                        <option value="">Sem baixa de estoque</option>
                        {estoque.semens.map((s) => (
                          <option key={s.id} value={s.id}>
                            {s.nome}
                          </option>
                        ))}
                      </select>
                    </div>
                    <div className="tauze-field-group">
                      <label className="tauze-label" htmlFor="lote-semen-deposito">
                        Depósito do sêmen
                      </label>
                      <select
                        id="lote-semen-deposito"
                        className="tauze-input"
                        value={semen.depositoId}
                        onChange={(e) => setSemen({ ...semen, depositoId: e.target.value })}
                      >
                        <option value="">Depósito...</option>
                        {estoque.depositos.map((d) => (
                          <option key={d.id} value={d.id}>
                            {d.nome}
                          </option>
                        ))}
                      </select>
                    </div>
                  </>
                )}

                {eventType !== 'Parto' && (
                  <div style={{ gridColumn: 'span 2' }}>
                    <label className="tauze-label">
                      <Syringe size={14} /> Hormônio / fármaco do lote (por matriz)
                    </label>
                    {itens.map((item, i) => (
                      <div
                        key={i}
                        style={{
                          display: 'grid',
                          gridTemplateColumns: '1.6fr 90px 1.2fr 32px',
                          gap: 6,
                          marginBottom: 6,
                        }}
                      >
                        <select
                          className="tauze-input"
                          aria-label={`Produto ${i + 1}`}
                          value={item.produtoId}
                          onChange={(e) => updItem(i, { produtoId: e.target.value })}
                        >
                          <option value="">Produto do estoque...</option>
                          {estoque.farmacos.map((p) => (
                            <option key={p.id} value={p.id}>
                              {p.nome}
                            </option>
                          ))}
                        </select>
                        <input
                          className="tauze-input"
                          inputMode="decimal"
                          placeholder="Qtd."
                          aria-label={`Quantidade por matriz do produto ${i + 1}`}
                          value={item.quantidade}
                          onChange={(e) => updItem(i, { quantidade: e.target.value })}
                        />
                        <select
                          className="tauze-input"
                          aria-label={`Depósito do produto ${i + 1}`}
                          value={item.depositoId}
                          onChange={(e) => updItem(i, { depositoId: e.target.value })}
                        >
                          <option value="">Depósito...</option>
                          {estoque.depositos.map((d) => (
                            <option key={d.id} value={d.id}>
                              {d.nome}
                            </option>
                          ))}
                        </select>
                        <button
                          type="button"
                          aria-label={`Remover produto ${i + 1}`}
                          onClick={() => setItens((prev) => prev.filter((_, j) => j !== i))}
                          style={{ background: 'none', border: 'none', cursor: 'pointer' }}
                        >
                          <X size={14} />
                        </button>
                      </div>
                    ))}
                    <button
                      type="button"
                      className="secondary-btn"
                      onClick={() =>
                        setItens((prev) => [
                          ...prev,
                          { produtoId: '', depositoId: '', quantidade: '' },
                        ])
                      }
                    >
                      <Plus size={12} /> Adicionar produto
                    </button>
                  </div>
                )}

                {/* TABELA DE CHECKLIST INDIVIDUAL */}
                {foraDaIdade.length > 0 && (
                  <div
                    role="status"
                    style={{ gridColumn: 'span 4', fontSize: 12, color: '#b45309' }}
                  >
                    {concordar(`${foraDaIdade.length} fêmea(s)`)} abaixo de{' '}
                    {idadeMinimaCoberturaMeses} meses fora da lista:{' '}
                    {foraDaIdade.map((a) => a.brinco).join(', ')}
                  </div>
                )}
                {lotAnimals.length > 0 && (
                  <div style={{ gridColumn: 'span 2', marginTop: '16px' }}>
                    <div
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'space-between',
                        marginBottom: '12px',
                      }}
                    >
                      <label className="tauze-label">
                        <Target size={14} /> Lista de Matrizes (
                        {visiveis.filter((a) => a.selected).length} de {visiveis.length}{' '}
                        selecionadas)
                      </label>
                      <button
                        type="button"
                        onClick={() => {
                          const allSelected = lotAnimals.every((a) => a.selected);
                          setLotAnimals(lotAnimals.map((a) => ({ ...a, selected: !allSelected })));
                        }}
                        style={{
                          background: 'none',
                          border: 'none',
                          color: 'hsl(var(--primary))',
                          fontSize: '13px',
                          fontWeight: 600,
                          cursor: 'pointer',
                        }}
                      >
                        {visiveis.every((a) => a.selected) ? 'Desmarcar Todas' : 'Selecionar Todas'}
                      </button>
                    </div>

                    <div style={{ display: 'flex', gap: 8, alignItems: 'center', marginBottom: 8 }}>
                      <input
                        className="tauze-input"
                        data-repro-leitura=""
                        aria-label="Ler brinco"
                        placeholder="Ler brinco e Enter: marca a matriz e vai ao resultado"
                        value={leitura}
                        onChange={(e) => setLeitura(e.target.value)}
                        onKeyDown={(e) => {
                          if (e.key === 'Enter') {
                            e.preventDefault();
                            lerBrinco();
                          }
                        }}
                        style={{ flex: 1 }}
                      />
                      <span style={{ fontSize: 12, fontWeight: 700, whiteSpace: 'nowrap' }}>
                        Lidas {lidos.size} de {visiveis.filter((a) => a.selected).length}
                      </span>
                    </div>
                    {leituraMsg && (
                      <div role="alert" style={{ fontSize: 12, color: '#b91c1c', marginBottom: 8 }}>
                        {leituraMsg}
                      </div>
                    )}

                    <div
                      style={{
                        maxHeight: '300px',
                        overflowY: 'auto',
                        borderRadius: '8px',
                      }}
                    >
                      <ModernTable
                        data={visiveis}
                        hideHeader={false}
                        emptyState={<></>}
                        columns={[
                          {
                            header: '',
                            width: '40px',
                            accessor: (item: any) => {
                              const idx = lotAnimals.findIndex((a) => a.id === item.id);
                              return (
                                <input
                                  type="checkbox"
                                  checked={item.selected}
                                  onChange={(e) => {
                                    const newAnimals = [...lotAnimals];
                                    newAnimals[idx].selected = e.target.checked;
                                    setLotAnimals(newAnimals);
                                  }}
                                  style={{ cursor: 'pointer' }}
                                />
                              );
                            },
                          },
                          {
                            header: 'Animal',
                            accessor: (item: any) => (
                              <span style={{ fontWeight: 600 }}>
                                {item.brinco}{' '}
                                <span style={{ fontWeight: 400, color: 'hsl(var(--text-muted))' }}>
                                  ({item.categoria || '-'})
                                </span>
                                {lidos.size > 0 && item.selected && !lidos.has(item.id) && (
                                  <span
                                    style={{
                                      marginLeft: 8,
                                      fontSize: 10,
                                      fontWeight: 800,
                                      color: '#1d4ed8',
                                      background: '#dbeafe',
                                      borderRadius: 6,
                                      padding: '2px 6px',
                                    }}
                                  >
                                    não lida
                                  </span>
                                )}
                                {motivoInelegivel(item, eventType, diasMinimosPosParto) && (
                                  <span
                                    style={{
                                      marginLeft: 8,
                                      fontSize: 10,
                                      fontWeight: 800,
                                      color: '#b45309',
                                      background: '#fef3c7',
                                      borderRadius: 6,
                                      padding: '2px 6px',
                                    }}
                                  >
                                    {motivoInelegivel(item, eventType, diasMinimosPosParto)}
                                  </span>
                                )}
                              </span>
                            ),
                          },
                          ...(eventType === 'Palpação'
                            ? [
                                {
                                  header: 'Resultado',
                                  width: '130px',
                                  accessor: (item: any) => {
                                    const idx = lotAnimals.findIndex((a) => a.id === item.id);
                                    return (
                                      <select
                                        className="tauze-input"
                                        style={{ padding: '4px', height: '30px', fontSize: '12px' }}
                                        data-repro-foco={item.id}
                                        value={item.diagnostico}
                                        disabled={!item.selected}
                                        onChange={(e) => {
                                          const newAnimals = [...lotAnimals];
                                          newAnimals[idx].diagnostico = e.target.value;
                                          setLotAnimals(newAnimals);
                                        }}
                                      >
                                        <option value="">Escolha…</option>
                                        <option value="Prenha">Prenha</option>
                                        <option value="Vazia">Vazia</option>
                                        <option value="Duvidosa">Duvidosa (re-toque)</option>
                                      </select>
                                    );
                                  },
                                },
                                {
                                  header: 'Gestação',
                                  width: '100px',
                                  accessor: (item: any) => {
                                    const idx = lotAnimals.findIndex((a) => a.id === item.id);
                                    return (
                                      <CampoNumero
                                        casas={0}
                                        className="tauze-input"
                                        style={{ padding: '4px', height: '30px', fontSize: '12px' }}
                                        placeholder="Dias"
                                        onKeyDown={(e) => proximoCampo(e, item.id, 'ecc')}
                                        disabled={item.diagnostico !== 'Prenha' || !item.selected}
                                        value={
                                          item.diagnostico === 'Prenha' ? item.dias_gestacao : ''
                                        }
                                        onChange={(e) => {
                                          const newAnimals = [...lotAnimals];
                                          newAnimals[idx].dias_gestacao = e.target.value;
                                          setLotAnimals(newAnimals);
                                        }}
                                      />
                                    );
                                  },
                                },
                              ]
                            : []),
                          ...(eventType === 'Palpação' || eventType === 'IATF'
                            ? [
                                {
                                  header: 'ECC',
                                  width: '80px',
                                  accessor: (item: any) => (
                                    <input
                                      type="text"
                                      inputMode="numeric"
                                      className="tauze-input"
                                      style={{
                                        padding: '4px',
                                        height: '30px',
                                        fontSize: '12px',
                                        borderColor:
                                          item.ecc && !eccValido(item.ecc) ? '#ef4444' : undefined,
                                      }}
                                      placeholder="1 a 5"
                                      aria-label={`ECC da matriz ${item.brinco}`}
                                      data-repro-ecc={item.id}
                                      {...(eventType === 'IATF'
                                        ? { 'data-repro-foco': item.id }
                                        : {})}
                                      disabled={!item.selected}
                                      value={item.ecc ?? ''}
                                      onKeyDown={(e) => proximoCampo(e, item.id, 'leitura')}
                                      onChange={(e) =>
                                        setLotAnimals((prev) =>
                                          prev.map((a) =>
                                            a.id === item.id ? { ...a, ecc: e.target.value } : a
                                          )
                                        )
                                      }
                                    />
                                  ),
                                },
                              ]
                            : []),
                          ...(eventType === 'Parto'
                            ? [
                                {
                                  header: 'Condição do Parto',
                                  width: '160px',
                                  accessor: (item: any) => {
                                    const idx = lotAnimals.findIndex((a) => a.id === item.id);
                                    return (
                                      <select
                                        className="tauze-input"
                                        style={{ padding: '4px', height: '30px', fontSize: '12px' }}
                                        data-repro-foco={item.id}
                                        value={item.condicao_parto}
                                        disabled={!item.selected}
                                        onChange={(e) => {
                                          const newAnimals = [...lotAnimals];
                                          newAnimals[idx].condicao_parto = e.target.value;
                                          setLotAnimals(newAnimals);
                                        }}
                                      >
                                        <option value="Normal">Normal</option>
                                        <option value="Distocia">Distocia (Difícil)</option>
                                        <option value="Natimorto">Nasceu morto</option>
                                        <option value="Aborto">Aborto</option>
                                      </select>
                                    );
                                  },
                                },
                                ...(['sexo', 'peso', 'brinco'] as const).map((campo) => ({
                                  header: {
                                    sexo: 'Sexo',
                                    peso: 'Peso (kg)',
                                    brinco: peloNome ? 'Nome' : 'Brinco',
                                  }[campo],
                                  width: '110px',
                                  accessor: (item: any) => {
                                    const semCria =
                                      !item.selected ||
                                      item.condicao_parto === 'Aborto' ||
                                      item.condicao_parto === 'Natimorto';
                                    const props = {
                                      className: 'tauze-input',
                                      style: { padding: '4px', height: '30px', fontSize: '12px' },
                                      'aria-label': `${campo === 'brinco' && peloNome ? 'nome' : campo} da cria de ${item.brinco}`,
                                      disabled: semCria || (campo === 'brinco' && !cadastrarCrias),
                                      value: item.cria[campo],
                                      onChange: (
                                        e: React.ChangeEvent<HTMLInputElement | HTMLSelectElement>
                                      ) =>
                                        setLotAnimals((prev) =>
                                          prev.map((a) =>
                                            a.id === item.id
                                              ? {
                                                  ...a,
                                                  cria: { ...a.cria, [campo]: e.target.value },
                                                }
                                              : a
                                          )
                                        ),
                                    };
                                    return campo === 'sexo' ? (
                                      <select {...props}>
                                        <option value="Macho">Macho</option>
                                        <option value="Fêmea">Fêmea</option>
                                      </select>
                                    ) : (
                                      <input
                                        {...props}
                                        inputMode={campo === 'peso' ? 'decimal' : undefined}
                                        placeholder={
                                          campo !== 'brinco'
                                            ? ''
                                            : peloNome
                                              ? 'Pode dar depois'
                                              : 'Provisório'
                                        }
                                      />
                                    );
                                  },
                                })),
                              ]
                            : []),
                        ]}
                      />
                    </div>
                  </div>
                )}
              </div>

              {/* CARD DE SEGURANÇA E PREDIÇÃO */}
              <div
                style={{
                  marginTop: '24px',
                  padding: '16px',
                  background: 'hsl(38 92% 50% / 0.1)',
                  border: '1.5px dashed hsl(38 92% 50% / 0.4)',
                  borderRadius: '12px',
                }}
              >
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '8px',
                    color: 'hsl(38 92% 40%)',
                    fontWeight: 800,
                    fontSize: '13px',
                    marginBottom: '8px',
                  }}
                >
                  <AlertTriangle size={18} /> Confirmação de impacto em massa
                </div>
                <div
                  style={{ fontSize: '14px', color: 'hsl(var(--text-main))', lineHeight: '1.5' }}
                >
                  {batchStats.summary}
                </div>
                {batchStats.predictedDate && (
                  <div
                    style={{
                      marginTop: '12px',
                      display: 'inline-block',
                      padding: '6px 12px',
                      background: 'hsl(var(--brand)/0.1)',
                      color: 'hsl(var(--brand))',
                      borderRadius: '6px',
                      fontSize: '12px',
                      fontWeight: 700,
                    }}
                  >
                    <CalendarDays
                      size={14}
                      style={{
                        display: 'inline',
                        verticalAlign: 'text-bottom',
                        marginRight: '4px',
                      }}
                    />
                    {batchStats.predictedDate}
                  </div>
                )}
              </div>
            </motion.div>
          )}

          {step === 3 && (
            <motion.div
              key="step3"
              initial={{ opacity: 0, scale: 0.9 }}
              animate={{ opacity: 1, scale: 1 }}
              style={{ textAlign: 'center', padding: '40px 0' }}
            >
              <div
                style={{
                  width: '80px',
                  height: '80px',
                  background: 'hsl(142 71% 45% / 0.1)',
                  borderRadius: '50%',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  margin: '0 auto 20px',
                }}
              >
                <CheckCircle2 size={40} style={{ color: 'hsl(142 71% 45%)' }} />
              </div>
              <h3
                style={{
                  fontSize: '20px',
                  fontWeight: 900,
                  color: 'hsl(142 71% 45%)',
                  marginBottom: '8px',
                }}
              >
                Lançamento Concluído!
              </h3>
              <p style={{ fontSize: '14px', color: 'hsl(var(--text-muted))' }}>
                O protocolo de {eventType} foi gravado com sucesso no histórico de{' '}
                <strong>{quantos(totalLancado, 'matriz', 'matrizes')}</strong>.
              </p>
            </motion.div>
          )}
        </AnimatePresence>
      </div>
    </SidePanel>
  );
};
