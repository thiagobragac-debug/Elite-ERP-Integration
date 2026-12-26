import {
  arrobasDeCarcaca,
  nomeDaCategoria,
  rendimentoDaEspecie,
  soDaEspecie,
  usaMetasDoGado,
  vendePorArroba,
} from '../../constants/especies';
import { decimal } from '../../utils/format';
import { quantos } from '../../lib/concordar';
import { showValidationAlert } from '../../utils/validationAlert';
import { getTodayStr, hojeBrasilia } from '../../utils/date';
import React, { useState, useEffect, useMemo, useRef } from 'react';
import toast from 'react-hot-toast';
import { useFormDraft } from '../../hooks/useFormDraft';
import { z } from 'zod';

import {
  Building,
  Users,
  Clock,
  Beef,
  Scale,
  Calendar,
  Layers,
  FileText,
  TrendingUp,
  Target,
  AlertTriangle,
  CheckCircle,
  ChevronRight,
} from 'lucide-react';
import { motion } from 'framer-motion';
import { SidePanel } from '../Layout/SidePanel';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useParametrosPecuaria } from '../../hooks/useParametrosPecuaria';
import { useCepea } from '../../contexts/CepeaContext';
import { useFonteMercado } from '../../hooks/useMercado';
import { sufixoCotacaoVelha } from '../../lib/marketIndicators';
import { SearchableSelect } from './SearchableSelect';
import { arrobasProduzidasPorAnimal } from '../../utils/zootecnia';
import {
  CurralSelect,
  PlanoDietasEditor,
  CurralEstrutura,
  buscarPesoEntradaDoLote,
  divergePesoEntrada,
  JANELA_PESAGEM_DIAS,
  type EtapaDieta,
  type PesoEntradaLote,
} from './ConfinementExtras';
import { CampoNumero } from '../Form/CampoNumero';

interface ConfinementFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  loading?: boolean;
  actionId?: number;
  /** Curral existente a editar. Com `isEditMode`, o formulário abre preenchido com ele. */
  initialData?: any | null;
  isEditMode?: boolean;
}

// Limites de entrada (espelhados em CHECKs no banco: migration 20260908110000).
const LIM = { nomeMax: 60, capacidadeMax: 20000, dofMax: 730, gmdMax: 5, pesoMax: 1500 } as const;

/** Valores gravados no curral e o nome que a criação do lote dá a cada um. */
const categoriasDoConfinamento = (especieId?: string | null): Record<string, string> => ({
  bezerro: 'Bezerro',
  novilho: 'Novilho',
  boi_gordo: nomeDaCategoria('terminado', especieId) ?? 'Terminado',
  vaca_descarte: `${nomeDaCategoria('matriz', especieId) ?? 'Matriz'} de Descarte`,
});
const FAIXA_DO_CONFINAMENTO: Record<string, string> = {
  bezerro: ' (até 12 meses)',
  novilho: ' (18-24 meses)',
  boi_gordo: ' (24+ meses)',
};

const todayLocalStr = () => hojeBrasilia();

export const ConfinementForm: React.FC<ConfinementFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  actionId,
  initialData = null,
  isEditMode = false,
}) => {
  const { activeFarm, activeTenantId } = useTenant();
  const { applyFarmFilter, especieId: criacaoAberta } = useFarmFilter();
  const { rendimentoCarcacaPct } = useParametrosPecuaria();
  const { live: cepea } = useCepea();
  const fonteMercado = useFonteMercado();
  // Cotação da @ usada na estimativa: CEPEA/ESALQ do dia; sem ela, referência fixa.
  const cotacaoCepea = cepea?.valorNum && cepea.valorNum > 0 ? cepea.valorNum : null;
  const [lots, setLots] = useState<any[]>([]);
  const [dietasPlano, setDietasPlano] = useState<{ id: string; nome: string }[]>([]);
  const [pesoLote, setPesoLote] = useState<(PesoEntradaLote & { chave: string }) | null>(null);
  const pesoEditadoRef = useRef(false);
  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `confinement_form_${activeTenantId}`,
    initialState: {
      nome_curral: '',
      capacidade_animais: '100',
      dof_alvo: '90',
      data_inicio: getTodayStr(),
      peso_entrada: '420',
      gmd_projetado: '1.5',
      lote_id: '',
      status: 'active',
      observacoes: '',
      categoria: 'novilho',
      curral_id: '',
      plano_dietas: [] as EtapaDieta[],
    },
    isOpen,
    // Em edição o hook não mexe no estado nem grava rascunho: o useEffect abaixo
    // preenche o formulário com os dados do curral.
    isEditMode,
  });

  useEffect(() => {
    if (!isOpen || !isEditMode || !initialData) {
      return;
    }
    setFormData({
      nome_curral: initialData.nome_curral ?? '',
      capacidade_animais: String(initialData.capacidade_animais ?? ''),
      dof_alvo: String(initialData.dof_alvo ?? ''),
      data_inicio: initialData.data_inicio ?? todayLocalStr(),
      peso_entrada: initialData.peso_entrada != null ? String(initialData.peso_entrada) : '',
      gmd_projetado: initialData.gmd_projetado != null ? String(initialData.gmd_projetado) : '',
      lote_id: initialData.lote_id ?? '',
      status: initialData.status ?? 'active',
      observacoes: initialData.observacoes ?? '',
      categoria: initialData.categoria ?? 'novilho',
      curral_id: initialData.curral_id ?? '',
      plano_dietas: Array.isArray(initialData.plano_dietas)
        ? initialData.plano_dietas.map((e: any) => ({
            dieta_id: String(e.dieta_id ?? ''),
            do_dia: String(e.do_dia ?? ''),
            ate_dia: e.ate_dia != null ? String(e.ate_dia) : '',
          }))
        : [],
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, isEditMode, initialData?.id]);

  const [loading, setLoading] = useState(false);
  const [activeEtapa, setActiveEtapa] = useState('dados');
  const submittingRef = useRef(false);

  // Sempre abre na etapa 1 (antes a etapa da última vez ficava guardada e a edição
  // abria direto na etapa 2).
  useEffect(() => {
    if (isOpen) {
      // eslint-disable-next-line react-hooks/set-state-in-effect
      setActiveEtapa('dados');
    }
  }, [isOpen]);

  // Lote é obrigatório para entrar no confinamento. Exceção: editar um curral antigo
  // que já foi criado sem lote (senão ele nunca mais poderia ser salvo).
  const loteObrigatorio = !isEditMode || !!initialData?.lote_id;

  const isDadosDone =
    !!formData.nome_curral && !!formData.capacidade_animais && !!formData.peso_entrada;
  const isPlanejamentoDone =
    !!formData.dof_alvo && !!formData.gmd_projetado && !!formData.data_inicio;

  const ETAPAS_CONFIG = [
    { id: 'dados', label: '1. Curral & Capacidade', icon: Building, color: '#3b82f6' },
    { id: 'planejamento', label: '2. Planejamento', icon: TrendingUp, color: '#10b981' },
  ];

  useEffect(() => {
    if (!isOpen || isEditMode || !activeTenantId) {
      return;
    }
    let vivo = true;
    supabase
      .from('dietas')
      .select('id, nome')
      .eq('tenant_id', activeTenantId)
      .order('nome', { ascending: true })
      .limit(200)
      .then(({ data }) => {
        if (vivo) {
          setDietasPlano((data as { id: string; nome: string }[]) ?? []);
        }
      });
    return () => {
      vivo = false;
    };
  }, [isOpen, isEditMode, activeTenantId]);

  // CONF-04: o lote escolhido traz a média das pesagens recentes; o peso só é preenchido se ainda não foi digitado
  useEffect(() => {
    if (!isOpen || isEditMode || !activeTenantId || !formData.lote_id || !formData.data_inicio) {
      return;
    }
    let vivo = true;
    const chave = `${formData.lote_id}|${formData.data_inicio}`;
    buscarPesoEntradaDoLote(activeTenantId, formData.lote_id, formData.data_inicio)
      .then((r) => {
        if (!vivo) {
          return;
        }
        setPesoLote({ ...r, chave });
        if (r.media && !pesoEditadoRef.current) {
          setFormData((prev: typeof formData) => ({ ...prev, peso_entrada: String(r.media) }));
        }
      })
      .catch(() => {
        /* sem pesagem de apoio: o peso continua digitado */
      });
    return () => {
      vivo = false;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, isEditMode, activeTenantId, formData.lote_id, formData.data_inicio]);
  const pesoLoteAtual =
    pesoLote && pesoLote.chave === `${formData.lote_id}|${formData.data_inicio}` ? pesoLote : null;

  const fetchLots = async () => {
    const { data } = await soDaEspecie(
      applyFarmFilter(
        supabase
          .from('lotes')
          .select('id, nome, especie_id, fazenda_id, fazendas(nome), animais(count)')
          .eq('tenant_id', activeTenantId)
          .eq('status', 'ATIVO')
          // Contagem só de animais vivos (sem vendidos/mortos/abatidos/excluídos).
          .in('animais.status', ['ATIVO', 'QUARENTENA'])
          .is('animais.deleted_at', null)
      ),
      criacaoAberta
    );
    if (data) {
      setLots(data);
    }
  };

  useEffect(() => {
    if (isOpen) {
      // eslint-disable-next-line react-hooks/set-state-in-effect
      fetchLots();
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, activeFarm, activeTenantId]);

  const confinementSchema = z.object({
    // O campo do formulário é `nome_curral`; o schema antigo exigia `nome`, que nunca
    // existe no estado, então a validação falhava sempre e o ciclo nunca era gravado.
    nome_curral: z
      .string()
      .trim()
      .min(2, 'O nome do curral deve ter no mínimo 2 caracteres')
      .max(LIM.nomeMax, `O nome do curral deve ter no máximo ${LIM.nomeMax} caracteres`),
    capacidade_animais: z.coerce
      .number()
      .int('A capacidade deve ser um número inteiro')
      .min(1, 'A capacidade deve ser maior que zero')
      .max(
        LIM.capacidadeMax,
        `A capacidade máxima é ${LIM.capacidadeMax.toLocaleString('pt-BR')} animais`
      ),
    dof_alvo: z.coerce
      .number()
      .int('O DOF alvo deve ser um número inteiro de dias')
      .min(1, 'Dias de confinamento (DOF) devem ser maiores que zero')
      .max(LIM.dofMax, `O DOF alvo máximo é ${LIM.dofMax} dias`),
    gmd_projetado: z.coerce
      .number()
      .min(0, 'O GMD projetado não pode ser negativo')
      .max(LIM.gmdMax, `O GMD projetado máximo é ${LIM.gmdMax} kg/dia`),
    peso_entrada: z.coerce
      .number()
      .min(1, 'Informe o peso médio de entrada (kg)')
      .max(LIM.pesoMax, `O peso de entrada máximo é ${LIM.pesoMax.toLocaleString('pt-BR')} kg`),
    lote_id: z
      .string()
      .refine((v) => !loteObrigatorio || !!v, 'Selecione o lote que será confinado'),
  });

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();

    // Trava síncrona contra duplo clique: `loading` só vale no próximo render e
    // várias gravações simultâneas chegavam ao banco (erro SQL cru no meio do sucesso).
    if (submittingRef.current) {
      return;
    }

    try {
      confinementSchema.parse(formData);
    } catch (err) {
      if (err instanceof z.ZodError) {
        showValidationAlert(err);
        return;
      }
    }

    submittingRef.current = true;
    setLoading(true);
    try {
      let finalData: typeof formData & { fazenda_id?: string } = { ...formData };
      if (!activeFarm && finalData.lote_id) {
        // Find the farm associated with the selected lote
        const selectedLot = lots.find((l) => String(l.id) === finalData.lote_id);
        if (selectedLot?.fazenda_id) {
          finalData = { ...finalData, fazenda_id: selectedLot.fazenda_id };
        }
      }
      await onSubmit(finalData);
      if (!isEditMode) {
        clearDraft();
      }
    } catch (err: any) {
      console.error(err);
      toast.error(err.message || 'Erro inesperado ao salvar.');
    } finally {
      // eslint-disable-next-line require-atomic-updates
      submittingRef.current = false;
      setLoading(false);
    }
  };

  const especieDoLote =
    lots.find((l) => String(l.id) === String(formData.lote_id))?.especie_id ??
    initialData?.especie_id ??
    criacaoAberta;

  // --- ZOO PREDICTIONS ENGINE ---
  const predicao = useMemo(() => {
    const pesoEntrada = parseFloat(String(formData.peso_entrada).replace(',', '.')) || 0;
    const gmd = parseFloat(String(formData.gmd_projetado).replace(',', '.')) || 0;
    const dof = parseInt(String(formData.dof_alvo)) || 0;
    const capacidade = parseInt(String(formData.capacidade_animais)) || 0;
    const cotacaoArroba = cotacaoCepea ?? 250;

    const pesoFinal = pesoEntrada + gmd * dof;
    const loteSel = lots.find((l) => String(l.id) === String(formData.lote_id));
    const especieId = loteSel?.especie_id ?? initialData?.especie_id;
    // Rendimento configurável (Configurações > Rebanho) para o gado; outra espécie usa o dela.
    const rendimentoCarcaca = rendimentoDaEspecie(rendimentoCarcacaPct, especieId) / 100;

    // null = não é vendido por arroba: a previsão fica só no peso e na data
    const arrobas = arrobasDeCarcaca(pesoFinal * rendimentoCarcaca, especieId);
    // Carcaça de saída − carcaça de entrada (rendimento de entrada menor): ver zootecnia.ts
    const ganhoArrobasPorAnimal = arrobasProduzidasPorAnimal(
      pesoEntrada,
      pesoFinal,
      rendimentoCarcaca * 100
    );
    // Lote x capacidade: o lote é a fonte da verdade do número de animais.
    const noLote = Number(loteSel?.animais?.[0]?.count ?? 0);
    const arrobasGanhosLote = ganhoArrobasPorAnimal * (noLote || capacidade);
    // a cotação é do boi: outra criação mostra só as arrobas
    const receitaBruta = usaMetasDoGado(especieId) ? arrobasGanhosLote * cotacaoArroba : null;

    let dataSaidaStr = '--/--/----';
    if (formData.data_inicio && dof > 0) {
      const dataSaida = new Date(`${formData.data_inicio}T12:00:00`);
      dataSaida.setDate(dataSaida.getDate() + dof);
      dataSaidaStr = dataSaida.toLocaleDateString('pt-BR');
    }

    const alertas: string[] = [];

    // Retroactive check
    const todayStr = getTodayStr();
    const isRetroactive = formData.data_inicio < todayStr;
    if (isRetroactive) {
      alertas.push('Data de início retroativa. Certifique-se de que o check-in está correto.');
    }
    if (formData.data_inicio > todayStr) {
      alertas.push('Data de início futura: o DOF só começa a contar a partir dela.');
    }
    if (dof > 0 && dof < 45) {
      alertas.push(
        `DOF alvo de ${dof} dias é curto para terminação em confinamento (usual: 80 a 120).`
      );
    } else if (dof > 200) {
      alertas.push(`DOF alvo de ${dof} dias é longo para confinamento; confira o custo do ciclo.`);
    }

    if (loteSel) {
      if (noLote === 0) {
        alertas.push(
          'O lote selecionado não tem animais cadastrados: as contas usarão a capacidade informada. Cadastre/aloque os animais no lote.'
        );
      } else if (capacidade !== noLote) {
        alertas.push(
          `O lote tem ${quantos(noLote, 'animal cadastrado', 'animais cadastrados')}, mas a capacidade informada é ${capacidade}. Confira.`
        );
      }
    }

    // Category based validation
    let minPeso = 150,
      maxPeso = 320;
    let minGMD = 0.6,
      maxGMD = 1.4;

    switch (formData.categoria) {
      case 'bezerro':
        minPeso = 150;
        maxPeso = 320;
        minGMD = 0.6;
        maxGMD = 1.4;
        break;
      case 'novilho':
        minPeso = 280;
        maxPeso = 440;
        minGMD = 1.0;
        maxGMD = 2.0;
        break;
      case 'boi_gordo':
        minPeso = 380;
        maxPeso = 560;
        minGMD = 1.2;
        maxGMD = 2.2;
        break;
      case 'vaca_descarte':
        minPeso = 300;
        maxPeso = 520;
        minGMD = 0.8;
        maxGMD = 1.6;
        break;
    }

    const catLabel = categoriasDoConfinamento(especieId)[formData.categoria || 'novilho'];

    if (pesoEntrada > 0 && pesoEntrada < minPeso) {
      alertas.push(`Peso de entrada baixo para ${catLabel}. Risco de estadia prolongada.`);
    }
    if (pesoEntrada > maxPeso) {
      alertas.push(`Peso de entrada muito alto para ${catLabel}.`);
    }

    if (gmd > maxGMD) {
      alertas.push(
        `GMD projetado muito alto para ${catLabel}. Verifique a viabilidade nutricional.`
      );
    } else if (gmd > 0 && gmd < minGMD) {
      alertas.push(`GMD projetado muito baixo para ${catLabel} em confinamento intensivo.`);
    }

    return {
      pesoFinal,
      arrobas,
      dataSaidaStr,
      arrobasGanhosLote,
      receitaBruta,
      cotacaoArroba,
      alertas,
    };
  }, [
    formData.peso_entrada,
    formData.gmd_projetado,
    formData.dof_alvo,
    formData.data_inicio,
    formData.capacidade_animais,
    formData.categoria,
    formData.lote_id,
    lots,
    rendimentoCarcacaPct,
    cotacaoCepea,
  ]);

  return (
    <SidePanel
      size="850px"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={() => {
        if (!isEditMode) {
          clearDraft();
        }
        onClose();
      }}
      onSubmit={handleSubmit}
      title={isEditMode ? 'Editar Curral de Confinamento' : 'Novo Curral de Confinamento'}
      subtitle={
        isEditMode
          ? 'Ajuste os dados do ciclo em andamento.'
          : 'Inicie um novo ciclo de terminação intensiva.'
      }
      icon={Building}
      loading={loading}
      submitLabel={isEditMode ? 'Salvar Alterações' : 'Iniciar Ciclo'}
      submitDisabled={!isDadosDone || !isPlanejamentoDone}
    >
      <div style={{ display: 'flex', gap: '24px' }}>
        {/* Left Sidebar - Phase Navigation */}
        <div
          style={{
            width: '220px',
            flexShrink: 0,
            display: 'flex',
            flexDirection: 'column',
            gap: '8px',
          }}
        >
          {ETAPAS_CONFIG.map((et) => {
            let isCompleted = false;
            if (et.id === 'dados') {
              isCompleted = isDadosDone;
            }
            if (et.id === 'planejamento') {
              isCompleted = isPlanejamentoDone;
            }

            const isActive = activeEtapa === et.id;
            const Icon = et.icon;

            return (
              <button
                key={et.id}
                type="button"
                onClick={() => {
                  if (et.id === 'planejamento' && !isDadosDone) {
                    import('react-hot-toast').then((m) =>
                      m.default.error('Preencha os campos obrigatórios da etapa anterior.')
                    );
                    return;
                  }
                  setActiveEtapa(et.id);
                }}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '12px',
                  padding: '12px',
                  borderRadius: '12px',
                  border: 'none',
                  background: isActive ? `${et.color}15` : 'transparent',
                  color: isActive ? et.color : 'hsl(var(--text-secondary))',
                  cursor: 'pointer',
                  textAlign: 'left',
                  fontWeight: isActive ? 700 : 500,
                  transition: 'all 0.2s',
                  boxShadow: isActive ? `inset 3px 0 0 ${et.color}` : 'none',
                }}
              >
                <div
                  style={{
                    width: '32px',
                    height: '32px',
                    borderRadius: '8px',
                    background: isCompleted
                      ? et.color
                      : isActive
                        ? `${et.color}30`
                        : 'hsl(var(--bg-main))',
                    color: isCompleted ? '#fff' : isActive ? et.color : 'hsl(var(--text-muted))',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                  }}
                >
                  {isCompleted ? <CheckCircle size={16} /> : <Icon size={16} />}
                </div>
                <span style={{ fontSize: '13px', flex: 1 }}>{et.label}</span>
                {isActive && <ChevronRight size={16} opacity={0.5} />}
              </button>
            );
          })}
        </div>

        {/* Right Content */}
        <div style={{ flex: 1, minWidth: 0 }}>
          <div
            style={{
              background: 'hsl(var(--bg-card))',
              border: '1px solid hsl(var(--border))',
              borderRadius: '16px',
              padding: '24px',
            }}
          >
            <div
              style={{
                marginBottom: '24px',
                paddingBottom: '16px',
                borderBottom: '1px solid hsl(var(--border))',
              }}
            >
              <h3
                style={{
                  margin: '0 0 4px 0',
                  fontSize: '18px',
                  display: 'flex',
                  alignItems: 'center',
                  gap: '8px',
                }}
              >
                {ETAPAS_CONFIG.find((e) => e.id === activeEtapa)?.label}
              </h3>
              <p style={{ margin: 0, fontSize: '13px', color: 'hsl(var(--text-muted))' }}>
                {activeEtapa === 'dados' &&
                  'Informações básicas sobre o curral e capacidade do lote.'}
                {activeEtapa === 'planejamento' &&
                  'Defina as metas zootécnicas e a data de início.'}
                {activeEtapa === 'insumos' &&
                  'Registre os insumos e vacinas utilizados no protocolo de entrada.'}
              </p>
            </div>

            {activeEtapa === 'dados' && (
              <motion.div initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }}>
                <div className="tauze-input-grid grid-col-2">
                  {!isEditMode && (
                    <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                      <label className="tauze-label">
                        <Building size={14} /> Curral cadastrado
                      </label>
                      <CurralSelect
                        tenantId={activeTenantId ?? null}
                        fazendaId={activeFarm?.id ?? null}
                        value={formData.curral_id}
                        onChange={(c) =>
                          setFormData({
                            ...formData,
                            curral_id: c?.id ?? '',
                            nome_curral: c ? c.nome : '',
                            capacidade_animais: c?.capacidade
                              ? String(c.capacidade)
                              : formData.capacidade_animais,
                          })
                        }
                      />
                    </div>
                  )}

                  <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                    <label className="tauze-label">
                      <Building size={14} /> Nome do Curral / Piquete
                    </label>
                    <input
                      className="tauze-input"
                      type="text"
                      maxLength={LIM.nomeMax}
                      placeholder="Ex: CURRAL-01, Terminação A..."
                      value={formData.nome_curral}
                      disabled={!isEditMode && !!formData.curral_id}
                      onChange={(e) => setFormData({ ...formData, nome_curral: e.target.value })}
                      required
                    />
                  </div>

                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Users size={14} /> Capacidade (Animais)
                    </label>
                    <CampoNumero
                      casas={0}
                      className="tauze-input"
                      min={1}
                      max={LIM.capacidadeMax}
                      placeholder="100"
                      value={formData.capacidade_animais}
                      onChange={(e) =>
                        setFormData({ ...formData, capacidade_animais: e.target.value })
                      }
                      required
                    />
                  </div>

                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Beef size={14} /> Categoria Animal
                    </label>
                    <select
                      className="tauze-input"
                      value={formData.categoria}
                      onChange={(e) => setFormData({ ...formData, categoria: e.target.value })}
                      required
                    >
                      {Object.entries(categoriasDoConfinamento(especieDoLote)).map(
                        ([valor, rotulo]) => (
                          <option key={valor} value={valor}>
                            {rotulo}
                            {FAIXA_DO_CONFINAMENTO[valor] ?? ''}
                          </option>
                        )
                      )}
                    </select>
                  </div>

                  {formData.curral_id && (
                    <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                      <CurralEstrutura curralId={formData.curral_id} />
                    </div>
                  )}

                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Scale size={14} /> Peso Médio Entrada (kg)
                    </label>
                    <CampoNumero
                      className="tauze-input"
                      min={1}
                      max={LIM.pesoMax}
                      placeholder="420.0"
                      value={formData.peso_entrada}
                      onChange={(e) => {
                        pesoEditadoRef.current = true;
                        setFormData({ ...formData, peso_entrada: e.target.value });
                      }}
                      required
                    />
                    {pesoLoteAtual && (
                      <small style={{ opacity: 0.8 }}>
                        {pesoLoteAtual.media
                          ? `Média das pesagens do lote: ${pesoLoteAtual.media.toLocaleString('pt-BR')} kg (${pesoLoteAtual.pesados} de ${pesoLoteAtual.total} animais pesados nos últimos ${JANELA_PESAGEM_DIAS} dias).`
                          : `Nenhum animal do lote foi pesado nos últimos ${JANELA_PESAGEM_DIAS} dias: o peso digitado não tem pesagem de apoio.`}
                        {divergePesoEntrada(
                          parseFloat(String(formData.peso_entrada).replace(',', '.')) || 0,
                          pesoLoteAtual.media
                        )
                          ? ' O valor informado difere mais de 5% da média pesada: confira.'
                          : ''}
                      </small>
                    )}
                  </div>
                </div>
              </motion.div>
            )}

            {activeEtapa === 'planejamento' && (
              <motion.div initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }}>
                <div className="tauze-input-grid grid-col-2">
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Clock size={14} /> DOF Alvo (Dias)
                    </label>
                    <CampoNumero
                      casas={0}
                      className="tauze-input"
                      min={1}
                      max={LIM.dofMax}
                      placeholder="90"
                      value={formData.dof_alvo}
                      onChange={(e) => setFormData({ ...formData, dof_alvo: e.target.value })}
                      required
                    />
                  </div>

                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <TrendingUp size={14} /> GMD Projetado (kg/dia)
                    </label>
                    <CampoNumero
                      className="tauze-input"
                      min={0}
                      max={LIM.gmdMax}
                      placeholder="1.50"
                      value={formData.gmd_projetado}
                      onChange={(e) => setFormData({ ...formData, gmd_projetado: e.target.value })}
                      required
                    />
                  </div>

                  <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                    <label className="tauze-label">
                      <Calendar size={14} /> Data de Início
                    </label>
                    <input
                      className="tauze-input"
                      type="date"
                      value={formData.data_inicio}
                      onChange={(e) => setFormData({ ...formData, data_inicio: e.target.value })}
                      required
                    />
                  </div>

                  <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                    <label className="tauze-label">
                      <Layers size={14} /> Lote Vinculado{loteObrigatorio ? ' *' : ''}
                    </label>
                    <SearchableSelect
                      value={formData.lote_id}
                      onChange={(val: any) => {
                        pesoEditadoRef.current = false;
                        setFormData({ ...formData, lote_id: val });
                      }}
                      options={[
                        { value: ``, label: `Selecionar Lote...` },
                        ...(lots || []).map((lot) => ({
                          value: String(lot.id),
                          label: `${String(
                            lot.nome
                          )} · ${quantos(Number(lot.animais?.[0]?.count ?? 0), 'animal', 'animais')}${
                            !activeFarm && lot.fazendas?.nome ? ` (${lot.fazendas.nome})` : ''
                          }`,
                          fazenda_id: lot.fazenda_id, // guardando referencia extra
                        })),
                      ]}
                    />
                  </div>

                  {!activeFarm && !formData.lote_id && (
                    <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                      <label className="tauze-label" style={{ color: '#ef4444' }}>
                        <AlertTriangle size={14} /> Atenção
                      </label>
                      <p style={{ fontSize: '13px', color: '#ef4444', marginTop: 0 }}>
                        No modo Global, você deve selecionar um lote para que o sistema saiba em
                        qual fazenda registrar este ciclo.
                      </p>
                    </div>
                  )}

                  <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                    <label className="tauze-label">
                      <FileText size={14} /> Observações do Check-in
                    </label>
                    <textarea
                      className="tauze-input tauze-textarea"
                      placeholder="Notas sobre o estado dos animais na entrada..."
                      value={formData.observacoes}
                      onChange={(e) => setFormData({ ...formData, observacoes: e.target.value })}
                      rows={3}
                    />
                  </div>

                  {!isEditMode && (
                    <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                      <label className="tauze-label">
                        <Target size={14} /> Plano de dietas (opcional): dieta por dia do ciclo
                      </label>
                      <PlanoDietasEditor
                        etapas={formData.plano_dietas}
                        dietas={dietasPlano}
                        onChange={(plano_dietas) => setFormData({ ...formData, plano_dietas })}
                      />
                    </div>
                  )}

                  {/* Oráculo de Planejamento */}
                  {predicao.pesoFinal > 0 && (
                    <div
                      style={{
                        gridColumn: 'span 2',
                        marginTop: '12px',
                        padding: '16px',
                        background: 'hsl(var(--brand) / 0.05)',
                        border: '1.5px dashed hsl(var(--brand) / 0.3)',
                        borderRadius: '12px',
                      }}
                    >
                      <div
                        style={{
                          display: 'flex',
                          alignItems: 'center',
                          gap: '8px',
                          color: 'hsl(var(--brand))',
                          fontWeight: 800,
                          fontSize: '13px',
                          marginBottom: '8px',
                        }}
                      >
                        <Target size={18} /> Projeção do Lote
                      </div>
                      <div
                        style={{
                          display: 'grid',
                          gridTemplateColumns: '1fr 1fr',
                          gap: '12px',
                          fontSize: '13px',
                          color: 'hsl(var(--text-main))',
                          lineHeight: '1.5',
                        }}
                      >
                        <div>
                          Peso de Saída (Média):{' '}
                          <strong>
                            {decimal(predicao.pesoFinal, 1)} kg
                            {predicao.arrobas !== null && ` (${decimal(predicao.arrobas, 1)} @)`}
                          </strong>
                          <br />
                          Previsão de Saída: <strong>{predicao.dataSaidaStr}</strong>
                        </div>
                        {predicao.arrobas !== null && (
                          <div>
                            Total Ganho Lote:{' '}
                            <strong>+{decimal(predicao.arrobasGanhosLote, 1)} @</strong>
                            {predicao.receitaBruta !== null && (
                              <>
                                <br />
                                Receita do ganho (R${' '}
                                {predicao.cotacaoArroba.toLocaleString('pt-BR', {
                                  minimumFractionDigits: 2,
                                })}
                                /@
                                {cotacaoCepea
                                  ? ` ${fonteMercado.rotuloCurto}${sufixoCotacaoVelha(cepea?.isoDate)}`
                                  : ' fixa, sem cotação'}
                                ):{' '}
                                <strong style={{ color: '#10b981' }}>
                                  R${' '}
                                  {predicao.receitaBruta.toLocaleString('pt-BR', {
                                    minimumFractionDigits: 2,
                                    maximumFractionDigits: 2,
                                  })}
                                </strong>
                              </>
                            )}
                          </div>
                        )}
                      </div>
                    </div>
                  )}

                  {predicao.alertas.length > 0 && (
                    <div
                      style={{
                        gridColumn: 'span 2',
                        marginTop: '12px',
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
                          marginBottom: '4px',
                        }}
                      >
                        <AlertTriangle size={18} /> Alertas de viabilidade
                      </div>
                      <div
                        style={{
                          display: 'flex',
                          flexDirection: 'column',
                          gap: '4px',
                          marginTop: '8px',
                          fontSize: '13px',
                          color: 'hsl(var(--text-main))',
                        }}
                      >
                        {predicao.alertas.map((a, i) => (
                          <div key={i}>• {a}</div>
                        ))}
                      </div>
                    </div>
                  )}
                </div>
              </motion.div>
            )}
          </div>
        </div>
      </div>
    </SidePanel>
  );
};
