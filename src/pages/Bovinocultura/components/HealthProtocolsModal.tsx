import React, { useState, useEffect, useMemo } from 'react';
import { parseLocalDate } from '../../../utils/zootecnia';
import {
  ShieldCheck,
  Plus,
  FlaskConical,
  Clock,
  Zap,
  History,
  Trash2,
  CalendarCheck,
  Info,
  CheckCircle2,
  AlertCircle,
} from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { useTenant } from '../../../contexts/TenantContext';
import toast from 'react-hot-toast';
import { DateInput } from '../../../components/Form/DateInput';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { fetchAllRows } from '../../../utils/supabasePaging';
import { CampoLoteFrasco } from '../../../components/Forms/CampoLoteFrasco';
import { TIPOS_MANEJO } from '../../../constants/sanidade';
import {
  carenciaValida,
  primeiroProblemaDoProtocolo,
  tipoDaEtapa,
} from '../../../utils/sanidadeProtocolo';

interface HealthProtocolsModalProps {
  isOpen: boolean;
  onClose: () => void;
  onApply: (protocol: any) => void;
}

const hojeLocalISO = () =>
  new Date(Date.now() - new Date().getTimezoneOffset() * 60000).toISOString().split('T')[0];

export const HealthProtocolsModal: React.FC<HealthProtocolsModalProps> = ({
  isOpen,
  onClose,
  onApply,
}) => {
  const { confirm } = useConfirm();
  const { activeFarm, activeTenantId } = useTenant();
  const { can } = usePermissions();
  const canWrite = can('bovinocultura_sanidade', 'write');
  const canDelete = can('bovinocultura_sanidade', 'delete');
  const [protocols, setProtocols] = useState<any[]>([]);
  const [selectedProtocol, setSelectedProtocol] = useState<any>(null);
  const [isCreating, setIsCreating] = useState(false);
  const [isApplying, setIsApplying] = useState(false);
  const [isEditingId, setIsEditingId] = useState<string | null>(null);
  const [targetType, setTargetType] = useState<'ANIMAL' | 'LOTE'>('ANIMAL');
  const [targetId, setTargetId] = useState('');
  const [stepProdutos, setStepProdutos] = useState<Record<number, string>>({});
  // SAN-04: por etapa, "sem baixa de estoque" + carência de abate; lote do frasco (D0); quem aplicou.
  const [stepSemBaixa, setStepSemBaixa] = useState<Record<number, boolean>>({});
  const [stepCarencia, setStepCarencia] = useState<Record<number, string>>({});
  const [stepLote, setStepLote] = useState<Record<number, { lote: string; validade: string }>>({});
  const [veterinario, setVeterinario] = useState('');
  const [aplicador, setAplicador] = useState('');
  const [depositoId, setDepositoId] = useState('');
  const [depositoOptions, setDepositoOptions] = useState<{ value: string; label: string }[]>([]);
  const [animalOptions, setAnimalOptions] = useState<{ value: string; label: string }[]>([]);
  const [loteOptions, setLoteOptions] = useState<{ value: string; label: string }[]>([]);
  const [loadingTargets, setLoadingTargets] = useState(false);
  const [startDate, setStartDate] = useState(
    () => new Date(Date.now() - new Date().getTimezoneOffset() * 60000).toISOString().split('T')[0]
  );

  const [newProtocol, setNewProtocol] = useState({
    name: '',
    category: 'VACINAÇÃO',
    description: '',
    steps: [{ day: 0, product: '', dose: '', via: 'Subcutânea' }],
  });

  const [availableProducts, setAvailableProducts] = useState<{ value: string; label: string }[]>(
    []
  );

  const fetchProducts = async () => {
    try {
      const tenantId = activeTenantId || activeFarm?.tenantId;
      if (!tenantId) {
        return;
      }

      const { data: catData, error: catErr } = await supabase
        .from('categorias_sistema')
        .select('id, nome')
        .eq('modulo', 'estoque')
        .eq('tenant_id', tenantId);
      if (catErr) {
        throw catErr;
      }

      const targetCatIds = catData
        ? catData
            .filter((c: any) => {
              const name = c.nome?.toLowerCase() || '';
              return name.includes('medicamento') || name.includes('vacina');
            })
            .map((c: any) => c.id)
        : [];

      // Sem .limit(): o PostgREST corta em 1000 linhas; percorre as páginas.
      const prodData = await fetchAllRows<{ id: string; nome: string }>((from, to) => {
        let query = supabase
          .from('produtos')
          .select('id, nome')
          .eq('tenant_id', tenantId)
          .eq('is_active', true)
          .eq('is_storable', true);

        if (targetCatIds.length > 0) {
          query = query.in('categoria_id', targetCatIds);
        }

        if (activeFarm?.id) {
          query = query.or(`fazenda_id.eq.${activeFarm.id},fazenda_id.is.null`);
        }
        return query.order('nome').order('id').range(from, to) as any;
      });

      setAvailableProducts(prodData.map((p) => ({ value: p.id, label: p.nome })));
    } catch (err) {
      console.error('Error fetching products for protocols:', err);
      toast.error('Erro ao carregar os produtos do estoque');
    }
  };

  const fetchDepositos = async () => {
    const tenantId = activeTenantId || activeFarm?.tenantId;
    if (!tenantId) {
      return;
    }
    let query = supabase
      .from('depositos')
      .select('id, nome, fazenda_id, created_at')
      .eq('tenant_id', tenantId)
      .eq('status', 'ativo')
      .is('deleted_at', null);
    if (activeFarm?.id) {
      query = query.or(`fazenda_id.eq.${activeFarm.id},fazenda_id.is.null`);
    }
    const { data } = await query.order('created_at');
    const lista = (data || []).map((d: any) => ({ value: d.id, label: d.nome }));
    setDepositoOptions(lista);
    setDepositoId((atual) =>
      atual && lista.some((d) => d.value === atual) ? atual : lista[0]?.value || ''
    );
  };

  const fetchProtocols = async () => {
    try {
      // Build query for system OR tenant protocols
      const { data, error } = await supabase
        .from('protocolo_sanitario_templates')
        .select(
          `
          *,
          protocolo_sanitario_etapas (*)
        `
        )
        .eq('status', 'ativo')
        .or(`is_sistema.eq.true,tenant_id.eq.${activeTenantId || activeFarm?.tenantId}`)
        .order('nome', { ascending: true });

      if (error) {
        throw error;
      }

      const allProtocols = data
        ? data.map((p) => ({
            ...p,
            name: p.nome,
            category: p.categoria,
            description: p.descricao,
            is_sistema: p.is_sistema,
            steps: p.protocolo_sanitario_etapas
              ? p.protocolo_sanitario_etapas
                  .sort((a: any, b: any) => a.dia_relativo - b.dia_relativo)
                  .map((step: any) => ({
                    ...step,
                    day: step.dia_relativo,
                    product: step.produto_nome || '',
                    produto_id: step.produto_id,
                    dose: step.dose,
                    via: step.via,
                    tipo: step.tipo,
                    sem_baixa: !!step.sem_baixa,
                    carencia_abate_dias: step.carencia_abate_dias,
                  }))
              : [],
          }))
        : [];

      setProtocols(allProtocols);
    } catch (err) {
      console.error('Error fetching protocols:', err);
      toast.error('Erro ao buscar protocolos');
    }
  };

  const fetchTargets = async () => {
    if (!activeTenantId && !activeFarm?.tenantId) {
      return;
    }
    setLoadingTargets(true);
    try {
      const tenantId = activeTenantId || activeFarm?.tenantId;

      // A tabela animais não tem `identificacao` (é `brinco`) e o status é gravado
      // em MAIÚSCULAS; animal em QUARENTENA também precisa receber protocolo.
      // fetchAllRows: o PostgREST corta em 1000 linhas e o rebanho passa disso.
      const animais = await fetchAllRows<{ id: string; brinco: string; nome: string | null }>(
        (from, to) =>
          supabase
            .from('animais')
            .select('id, brinco, nome')
            .eq('tenant_id', tenantId)
            .is('deleted_at', null)
            .in('status', ['ATIVO', 'QUARENTENA'])
            .order('brinco')
            .order('id')
            .range(from, to) as any
      );
      setAnimalOptions(
        animais.map((a) => ({ value: a.id, label: `#${a.brinco}${a.nome ? ` - ${a.nome}` : ''}` }))
      );

      const lotes = await fetchAllRows<{ id: string; nome: string }>(
        (from, to) =>
          supabase
            .from('lotes')
            .select('id, nome')
            .eq('tenant_id', tenantId)
            .is('deleted_at', null)
            .ilike('status', 'ativo')
            .order('nome')
            .order('id')
            .range(from, to) as any
      );
      setLoteOptions(lotes.map((l) => ({ value: l.id, label: l.nome })));
    } catch (err) {
      console.error('Error fetching targets:', err);
      toast.error('Erro ao carregar animais e lotes');
    } finally {
      setLoadingTargets(false);
    }
  };

  useEffect(() => {
    if (isOpen) {
      // eslint-disable-next-line react-hooks/set-state-in-effect
      fetchProducts();
      fetchDepositos();
      fetchProtocols();
      fetchTargets();
    }
  }, [isOpen, activeFarm, activeTenantId]);

  const handleDeleteProtocol = async (id: string) => {
    if (!canDelete) {
      return toast.error('Seu perfil não tem permissão para excluir protocolos.');
    }
    const isConfirmed = await confirm({
      title: 'Atenção',
      description: 'Deseja excluir este protocolo?',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }

    try {
      const protocol = protocols.find((p) => p.id === id);
      if (protocol && protocol.is_sistema) {
        return toast.error('Protocolos do sistema não podem ser excluídos.');
      }

      const { data: apagados, error } = await supabase
        .from('protocolo_sanitario_templates')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId)
        .select('id');

      if (error) {
        throw error;
      }
      if (!apagados || apagados.length === 0) {
        throw new Error('O protocolo não foi excluído (sem permissão ou já removido).');
      }

      setProtocols((prev) => prev.filter((p) => p.id !== id));
      if (selectedProtocol?.id === id) {
        setSelectedProtocol(null);
      }
      toast.success('Protocolo excluído com sucesso!');
    } catch (err) {
      console.error('Error deleting protocol:', err);
      toast.error('Erro ao excluir protocolo');
    }
  };

  const handleAddStep = () => {
    setNewProtocol({
      ...newProtocol,
      steps: [...newProtocol.steps, { day: 0, product: '', dose: '', via: 'Subcutânea' }],
    });
  };

  const handleSaveProtocol = async () => {
    if (!newProtocol.name) {
      return toast.error('Dê um nome ao protocolo');
    }

    if (!canWrite) {
      return toast.error('Seu perfil não tem permissão para salvar protocolos.');
    }
    if (newProtocol.steps.length === 0) {
      return toast.error('Adicione ao menos uma etapa ao protocolo');
    }
    if (newProtocol.steps.some((st: any) => !String(st.product || '').trim() && !st.produto_id)) {
      return toast.error('Todas as etapas precisam de um produto');
    }
    // SAN-04: etapa sem produto do estoque só vale com "sem baixa de estoque" e a carência de abate.
    const problemaEtapa = primeiroProblemaDoProtocolo(newProtocol.steps as any);
    if (problemaEtapa) {
      return toast.error(problemaEtapa);
    }
    // Etapa com produto e sem dose: ao confirmar o manejo agendado o estoque baixaria 1 unidade por animal.
    const semDose = newProtocol.steps.find(
      (st: any) =>
        (String(st.product || '').trim() || st.produto_id) && !/d/.test(String(st.dose || ''))
    );
    if (semDose) {
      return toast.error(
        `Informe a dose da etapa do dia ${semDose.day} (ex.: 5 ml, 1 ml/50 kg): sem ela o estoque não baixa certo.`
      );
    }

    // Sort steps by day to ensure logical ordering
    const sortedSteps = [...newProtocol.steps].sort((a, b) => a.day - b.day);

    try {
      // Protocolo do sistema nunca é alterado: salvar vira uma CÓPIA do tenant (id nulo).
      const isSystemCopy =
        !!isEditingId && protocols.find((p) => p.id === isEditingId)?.is_sistema === true;

      // Template + etapas numa única transação no servidor (antes: 3 chamadas soltas, e o
      // DELETE das etapas antigas ignorava erro, podendo duplicar/perder etapas).
      const { error } = await supabase.rpc('salvar_protocolo_sanitario_template', {
        p_template_id: isEditingId && !isSystemCopy ? isEditingId : null,
        p_fazenda_id: activeFarm?.id || null,
        p_nome: newProtocol.name.trim(),
        p_categoria: newProtocol.category,
        p_descricao: newProtocol.description?.trim() || null,
        p_etapas: sortedSteps.map((step: any) => ({
          dia_relativo: step.day,
          produto_id: step.produto_id || null,
          produto_nome: step.product,
          dose: step.dose,
          via: step.via,
          tipo: tipoDaEtapa(step as any, newProtocol.category),
          sem_baixa: step.produto_id ? false : !!step.sem_baixa,
          carencia_abate_dias: step.produto_id ? null : Number(step.carencia_abate_dias),
        })),
      });
      if (error) {
        throw error;
      }
      toast.success(
        isEditingId && !isSystemCopy
          ? 'Protocolo atualizado com sucesso!'
          : 'Protocolo criado com sucesso!'
      );

      await fetchProtocols();

      setIsCreating(false);
      setIsEditingId(null);
      setNewProtocol({
        name: '',
        category: 'VACINAÇÃO',
        description: '',
        steps: [{ day: 0, product: '', dose: '', via: 'Subcutânea' }],
      });
    } catch (err) {
      console.error('Error saving protocol:', err);
      toast.error(`Erro ao salvar protocolo: ${(err as any)?.message || 'tente novamente'}`);
    }
  };

  // Etapas dos protocolos do sistema não têm produto de estoque (cada fazenda tem os
  // seus). Na aplicação o usuário vincula; sem vínculo a etapa é registrada mas NÃO
  // baixa estoque nem gera custo. Sugere o produto cujo nome casa com o da etapa.
  const sugestaoProduto = (step: any): string => {
    const nome = String(step?.product || '')
      .trim()
      .toLowerCase();
    if (!nome) {
      return '';
    }
    const achado = availableProducts.find((p: any) => {
      const l = String(p.label || '').toLowerCase();
      return l === nome || l.includes(nome) || nome.includes(l);
    });
    return achado ? String(achado.value) : '';
  };
  const produtoDaEtapa = (step: any, idx: number): string =>
    step?.produto_id ? String(step.produto_id) : (stepProdutos[idx] ?? sugestaoProduto(step));
  const semBaixaDaEtapa = (step: any, idx: number): boolean =>
    stepSemBaixa[idx] ?? !!step?.sem_baixa;
  const carenciaDaEtapa = (step: any, idx: number): string | number | null =>
    stepCarencia[idx] ?? step?.carencia_abate_dias ?? null;

  const handleConfirmApplication = () => {
    if (!canWrite) {
      return toast.error('Seu perfil não tem permissão para aplicar protocolos.');
    }
    if (!targetId) {
      return toast.error('Selecione um animal ou lote');
    }
    const protocolComEstoque = {
      ...selectedProtocol,
      steps: selectedProtocol.steps.map((step: any, idx: number) => {
        const pid = produtoDaEtapa(step, idx);
        const prod = availableProducts.find((p: any) => String(p.value) === pid);
        const base = {
          ...step,
          tipo: tipoDaEtapa(step, selectedProtocol.category),
          lote_produto: stepLote[idx]?.lote || undefined,
          validade_produto: stepLote[idx]?.validade || undefined,
        };
        return pid
          ? { ...base, produto_id: pid, product: prod?.label || step.product, sem_baixa: false }
          : {
              ...base,
              produto_id: null,
              sem_baixa: semBaixaDaEtapa(step, idx),
              carencia_abate_dias: carenciaDaEtapa(step, idx),
            };
      }),
    };
    // SAN-04: etapa sem produto exige "sem baixa de estoque" + carência; do contrário o animal sairia
    // liberado para o embarque no dia seguinte.
    const problema = primeiroProblemaDoProtocolo(protocolComEstoque.steps);
    if (problema) {
      return toast.error(problema);
    }
    onApply({
      protocol: protocolComEstoque,
      targetType,
      targetId,
      startDate,
      veterinario: veterinario.trim() || undefined,
      aplicador: aplicador.trim() || undefined,
      depositoId: depositoId || undefined,
    });
    setIsApplying(false);
    onClose();
  };

  // --- ENGINE PREDITIVA DE CALENDÁRIO ---
  const smartSchedule = useMemo(() => {
    if (!selectedProtocol || !startDate) {
      return [];
    }

    // Calendário LOCAL: new Date('YYYY-MM-DD') lê como UTC e mostrava o D0 um dia antes.
    const baseDate = parseLocalDate(startDate);
    if (!baseDate) {
      return [];
    }

    return selectedProtocol.steps.map((step: any) => {
      const scheduledDate = new Date(baseDate);
      scheduledDate.setDate(scheduledDate.getDate() + (parseInt(step.day) || 0));
      return {
        ...step,
        scheduledDateStr: scheduledDate.toLocaleDateString('pt-BR', {
          day: '2-digit',
          month: '2-digit',
          year: 'numeric',
        }),
        isToday: step.day === 0,
      };
    });
  }, [selectedProtocol, startDate]);

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={(e) => {
        e.preventDefault();
        if (isApplying) {
          handleConfirmApplication();
        } else if (isCreating) {
          handleSaveProtocol();
        } else {
          setIsApplying(true);
        }
      }}
      title="Central de Protocolos"
      subtitle="Padronização de manejos sanitários e preventivos"
      icon={ShieldCheck}
      submitLabel={
        isApplying ? 'Confirmar Aplicação' : isCreating ? 'Salvar Protocolo' : 'Aplicar Protocolo'
      }
      hideSubmit={(!selectedProtocol && !isCreating) || !canWrite}
      size="950px"
    >
      <div
        style={{
          display: 'grid',
          gridTemplateColumns: '320px 1fr',
          gap: '24px',
          minHeight: '500px',
          gridColumn: 'span 4',
          overflow: 'visible',
        }}
      >
        <div
          className="no-scrollbar"
          style={{
            borderRight: '1px solid hsl(var(--border))',
            paddingRight: '20px',
            display: 'flex',
            flexDirection: 'column',
            gap: '12px',
            overflowY: 'auto',
            maxHeight: 'calc(100vh - 180px)',
          }}
        >
          <div
            style={{
              padding: '4px 0',
              borderBottom: '1px solid hsl(var(--border))',
              marginBottom: '12px',
            }}
          >
            {canWrite && (
              <button
                type="button"
                className="primary-btn"
                style={{
                  width: '100%',
                  padding: '10px',
                  fontSize: '11px',
                  justifyContent: 'center',
                }}
                onClick={() => {
                  setIsCreating(true);
                  setSelectedProtocol(null);
                  setIsApplying(false);
                  setIsEditingId(null);
                }}
              >
                <Plus size={14} /> NOVO PROTOCOLO
              </button>
            )}
          </div>
          <div
            style={{
              fontSize: '10px',
              fontWeight: 900,
              textTransform: 'uppercase',
              color: 'hsl(var(--text-muted))',
              marginBottom: '8px',
            }}
          >
            Modelos Ativos
          </div>
          <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
            {protocols.map((p) => {
              const isActive = selectedProtocol?.id === p.id && !isCreating;
              return (
                <div key={p.id} style={{ position: 'relative' }} className="group">
                  <motion.button
                    whileHover={{ y: -2, boxShadow: '0 4px 12px rgba(0,0,0,0.1)' }}
                    type="button"
                    style={{
                      width: '100%',
                      padding: '12px',
                      borderRadius: '12px',
                      border: isActive
                        ? '1px solid transparent'
                        : '1px solid hsl(var(--border)/0.5)',
                      background: isActive ? 'hsl(var(--brand)/0.15)' : 'rgba(255, 255, 255, 0.02)',
                      color: isActive ? 'hsl(var(--brand))' : 'hsl(var(--text-secondary))',
                      display: 'flex',
                      alignItems: 'center',
                      gap: '10px',
                      textAlign: 'left',
                      cursor: 'pointer',
                      transition: 'all 0.2s',
                      paddingRight: p.is_sistema || !canDelete ? '12px' : '40px',
                      boxShadow: isActive ? 'inset 3px 0 0 hsl(var(--brand))' : 'none',
                    }}
                    onClick={() => {
                      setSelectedProtocol(p);
                      setStepProdutos({});
                      setStepSemBaixa({});
                      setStepCarencia({});
                      setStepLote({});
                      setIsCreating(false);
                      setIsApplying(false);
                      setIsEditingId(null);
                    }}
                  >
                    <div
                      style={{ color: isActive ? 'hsl(var(--brand))' : 'hsl(var(--text-muted))' }}
                    >
                      {p.category === 'VACINAÇÃO' ? <Zap size={14} /> : <FlaskConical size={14} />}
                    </div>
                    <div style={{ flex: 1 }}>
                      <div
                        style={{
                          fontSize: '12px',
                          fontWeight: isActive ? 800 : 600,
                          color: isActive ? 'hsl(var(--brand))' : 'hsl(var(--text-main))',
                        }}
                      >
                        {p.name || p.nome}
                      </div>
                      <div
                        style={{
                          fontSize: '9px',
                          fontWeight: 700,
                          opacity: 0.6,
                          color: 'hsl(var(--text-muted))',
                        }}
                      >
                        <div style={{ display: 'flex', alignItems: 'center', gap: '4px' }}>
                          <span>{p.category || p.categoria}</span>
                          {p.is_sistema && (
                            <span
                              style={{
                                background: 'var(--brand)',
                                color: 'white',
                                padding: '1px 4px',
                                borderRadius: '4px',
                                fontSize: '8px',
                              }}
                            >
                              SISTEMA
                            </span>
                          )}
                        </div>
                      </div>
                    </div>
                  </motion.button>
                  {!p.is_sistema && canDelete && (
                    <button
                      type="button"
                      onClick={(e) => {
                        e.stopPropagation();
                        handleDeleteProtocol(p.id);
                      }}
                      style={{
                        position: 'absolute',
                        right: '10px',
                        top: '50%',
                        transform: 'translateY(-50%)',
                        background: 'transparent',
                        border: 'none',
                        color: '#ef4444',
                        cursor: 'pointer',
                        padding: '8px',
                        borderRadius: '8px',
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'center',
                        opacity: isActive ? 1 : 0.4,
                      }}
                      title="Excluir Protocolo"
                    >
                      <Trash2 size={14} />
                    </button>
                  )}
                </div>
              );
            })}
          </div>
        </div>

        <div style={{ overflowY: 'auto', paddingRight: '10px' }}>
          <AnimatePresence mode="wait">
            {isApplying ? (
              <motion.div
                key="apply"
                initial={{ opacity: 0, x: 10 }}
                animate={{ opacity: 1, x: 0 }}
                exit={{ opacity: 0, x: -10 }}
              >
                <div style={{ marginBottom: '24px' }}>
                  <div
                    style={{
                      fontSize: '10px',
                      fontWeight: 900,
                      color: 'hsl(var(--brand))',
                      marginBottom: '4px',
                    }}
                  >
                    APLICAÇÃO
                  </div>
                  <h3 style={{ margin: 0, fontSize: '18px', fontWeight: 900 }}>
                    Destino do Manejo
                  </h3>
                  <p style={{ fontSize: '13px', color: 'hsl(var(--text-muted))' }}>
                    Protocolo: <strong>{selectedProtocol?.name}</strong>
                  </p>
                </div>

                <div style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}>
                  <div
                    style={{
                      display: 'flex',
                      background: 'hsl(var(--bg-main))',
                      padding: '4px',
                      borderRadius: '10px',
                      gap: '4px',
                    }}
                  >
                    <button
                      type="button"
                      onClick={() => setTargetType('ANIMAL')}
                      style={{
                        flex: 1,
                        padding: '8px',
                        fontSize: '11px',
                        fontWeight: 800,
                        borderRadius: '8px',
                        background: targetType === 'ANIMAL' ? 'white' : 'transparent',
                        border: 'none',
                        cursor: 'pointer',
                      }}
                    >
                      ANIMAL INDIVIDUAL
                    </button>
                    <button
                      type="button"
                      onClick={() => setTargetType('LOTE')}
                      style={{
                        flex: 1,
                        padding: '8px',
                        fontSize: '11px',
                        fontWeight: 800,
                        borderRadius: '8px',
                        background: targetType === 'LOTE' ? 'white' : 'transparent',
                        border: 'none',
                        cursor: 'pointer',
                      }}
                    >
                      LOTE COLETIVO
                    </button>
                  </div>

                  <div className="tauze-input-grid grid-col-1 animate-slide-up">
                    <div className="tauze-field-group">
                      <label className="tauze-label">
                        {targetType === 'ANIMAL'
                          ? 'Identificação do Animal'
                          : 'Identificação do Lote'}
                      </label>
                      <SearchableSelect
                        options={targetType === 'ANIMAL' ? animalOptions : loteOptions}
                        value={targetId}
                        onChange={setTargetId}
                        placeholder={`Selecionar ${targetType === 'ANIMAL' ? 'Animal' : 'Lote'}...`}
                        disabled={loadingTargets}
                      />
                    </div>

                    <div className="tauze-field-group">
                      <label className="tauze-label">Data de Início (D0)</label>
                      <DateInput
                        type="date"
                        className="tauze-input"
                        value={startDate}
                        onChange={(e) => setStartDate(e.target.value)}
                      />
                    </div>
                  </div>

                  <div style={{ marginTop: '16px' }} data-testid="vinculo-estoque">
                    <div
                      style={{
                        fontSize: '10px',
                        fontWeight: 900,
                        color: 'hsl(var(--text-muted))',
                        textTransform: 'uppercase',
                        marginBottom: '8px',
                      }}
                    >
                      Produto de cada etapa
                    </div>
                    <div
                      style={{
                        fontSize: '11px',
                        color: 'hsl(var(--text-muted))',
                        marginBottom: '10px',
                      }}
                    >
                      Escolha o produto do estoque: dele vêm a carência, a baixa do estoque e o
                      custo. Se o produto não está no estoque, marque "sem baixa de estoque" e
                      informe a carência de abate (0 se não houver).
                    </div>
                    <div className="tauze-input-grid grid-col-3" style={{ marginBottom: '12px' }}>
                      <div className="tauze-field-group">
                        <label className="tauze-label">Veterinário / responsável</label>
                        <input
                          className="tauze-input"
                          value={veterinario}
                          onChange={(e) => setVeterinario(e.target.value)}
                          placeholder="Nome (opcional)"
                        />
                      </div>
                      <div className="tauze-field-group">
                        <label className="tauze-label">Quem aplicou</label>
                        <input
                          className="tauze-input"
                          value={aplicador}
                          onChange={(e) => setAplicador(e.target.value)}
                          placeholder="Nome (opcional)"
                        />
                      </div>
                      <div className="tauze-field-group">
                        <label className="tauze-label">Depósito do estoque</label>
                        <SearchableSelect
                          options={depositoOptions}
                          value={depositoId}
                          onChange={(v: string) => {
                            setDepositoId(v);
                            setStepLote({});
                          }}
                          placeholder="Depósito"
                        />
                      </div>
                    </div>
                    {selectedProtocol?.steps?.map((step: any, idx: number) => {
                      const pid = produtoDaEtapa(step, idx);
                      const semBaixa = semBaixaDaEtapa(step, idx);
                      const carencia = carenciaDaEtapa(step, idx);
                      const realizadaAgora = Number(step.day) === 0 && startDate <= hojeLocalISO();
                      return (
                        <div
                          key={`vinculo-${idx}`}
                          className="tauze-field-group"
                          style={{ marginBottom: '12px' }}
                        >
                          <label className="tauze-label">
                            D{step.day} · {step.product || 'Etapa'}{' '}
                            {step.dose ? `(${step.dose})` : ''}
                          </label>
                          {step.produto_id ? (
                            <div style={{ fontSize: '12px', fontWeight: 600 }}>
                              {availableProducts.find(
                                (p) => String(p.value) === String(step.produto_id)
                              )?.label || step.product}
                            </div>
                          ) : (
                            <SearchableSelect
                              options={availableProducts}
                              value={pid}
                              onChange={(v: string) => {
                                setStepProdutos((prev) => ({ ...prev, [idx]: v }));
                                setStepLote((prev) => ({
                                  ...prev,
                                  [idx]: { lote: '', validade: '' },
                                }));
                              }}
                              placeholder="Escolha o produto do estoque"
                            />
                          )}
                          {!pid && (
                            <div
                              style={{
                                display: 'flex',
                                gap: '12px',
                                alignItems: 'center',
                                marginTop: '6px',
                              }}
                            >
                              <label style={{ fontSize: '12px', display: 'flex', gap: '6px' }}>
                                <input
                                  type="checkbox"
                                  checked={semBaixa}
                                  onChange={(e) =>
                                    setStepSemBaixa((prev) => ({
                                      ...prev,
                                      [idx]: e.target.checked,
                                    }))
                                  }
                                />
                                Sem baixa de estoque
                              </label>
                              {semBaixa && (
                                <input
                                  type="number"
                                  min={0}
                                  className="tauze-input"
                                  style={{ height: '32px', width: '190px' }}
                                  placeholder="Carência de abate (dias)"
                                  value={carencia ?? ''}
                                  aria-invalid={!carenciaValida(carencia)}
                                  onChange={(e) =>
                                    setStepCarencia((prev) => ({ ...prev, [idx]: e.target.value }))
                                  }
                                />
                              )}
                            </div>
                          )}
                          {pid && realizadaAgora && (
                            <div style={{ marginTop: '6px' }}>
                              <div style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                                Lote do frasco (do estoque)
                              </div>
                              <CampoLoteFrasco
                                produtoId={pid}
                                depositoId={depositoId}
                                value={stepLote[idx]?.lote || ''}
                                onChange={(lote, validade) =>
                                  setStepLote((prev) => ({ ...prev, [idx]: { lote, validade } }))
                                }
                              />
                            </div>
                          )}
                        </div>
                      );
                    })}
                  </div>

                  <div style={{ marginTop: '16px' }}>
                    <div
                      style={{
                        fontSize: '10px',
                        fontWeight: 900,
                        color: 'hsl(var(--text-muted))',
                        textTransform: 'uppercase',
                        marginBottom: '16px',
                      }}
                    >
                      Projeção do Calendário Zootécnico
                    </div>

                    {smartSchedule.length === 0 ? (
                      <div
                        style={{
                          display: 'flex',
                          flexDirection: 'column',
                          alignItems: 'center',
                          justifyContent: 'center',
                          padding: '32px 16px',
                          background: 'hsl(var(--bg-card))',
                          border: '1px dashed hsl(var(--border))',
                          borderRadius: '12px',
                          textAlign: 'center',
                          opacity: 0.6,
                        }}
                      >
                        <CalendarCheck
                          size={24}
                          style={{ color: 'hsl(var(--text-muted))', marginBottom: '8px' }}
                        />
                        <span
                          style={{
                            fontSize: '12px',
                            fontWeight: 600,
                            color: 'hsl(var(--text-main))',
                          }}
                        >
                          O calendário será gerado aqui
                        </span>
                        <span style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                          Preencha a data inicial e defina os fármacos do protocolo
                        </span>
                      </div>
                    ) : (
                      <div style={{ position: 'relative', paddingLeft: '16px' }}>
                        {/* Linha da Timeline */}
                        <div
                          style={{
                            position: 'absolute',
                            left: '27px',
                            top: '24px',
                            bottom: '24px',
                            width: '2px',
                            background: 'hsl(var(--border))',
                            zIndex: 0,
                          }}
                        />

                        <div
                          style={{
                            display: 'flex',
                            flexDirection: 'column',
                            gap: '12px',
                            position: 'relative',
                            zIndex: 1,
                          }}
                        >
                          {smartSchedule.map((step: any, idx: number) => (
                            <div
                              key={idx}
                              style={{ display: 'flex', alignItems: 'flex-start', gap: '16px' }}
                            >
                              <div
                                style={{
                                  width: '24px',
                                  height: '24px',
                                  borderRadius: '50%',
                                  background: step.isToday
                                    ? 'hsl(var(--brand))'
                                    : 'hsl(var(--bg-main))',
                                  border: step.isToday ? 'none' : '2px solid hsl(var(--border))',
                                  display: 'flex',
                                  alignItems: 'center',
                                  justifyContent: 'center',
                                  color: step.isToday ? 'white' : 'transparent',
                                  marginTop: '4px',
                                }}
                              >
                                {step.isToday && <CheckCircle2 size={14} />}
                              </div>
                              <div
                                style={{
                                  flex: 1,
                                  padding: '12px 16px',
                                  background: step.isToday ? 'hsl(var(--brand)/0.05)' : 'white',
                                  border: `1px solid ${step.isToday ? 'hsl(var(--brand)/0.3)' : 'hsl(var(--border))'}`,
                                  borderRadius: '12px',
                                }}
                              >
                                <div
                                  style={{
                                    display: 'flex',
                                    justifyContent: 'space-between',
                                    alignItems: 'center',
                                    marginBottom: '4px',
                                  }}
                                >
                                  <span
                                    style={{
                                      fontSize: '10px',
                                      fontWeight: 900,
                                      background: step.isToday
                                        ? 'hsl(var(--brand)/0.2)'
                                        : 'hsl(var(--brand)/0.1)',
                                      color: step.isToday
                                        ? 'hsl(var(--brand))'
                                        : 'hsl(var(--brand))',
                                      padding: '4px 10px',
                                      borderRadius: '12px',
                                      letterSpacing: '0.5px',
                                    }}
                                  >
                                    D{step.day}
                                  </span>
                                  <span
                                    style={{
                                      fontSize: '13px',
                                      fontWeight: 800,
                                      color: 'hsl(var(--text-main))',
                                    }}
                                  >
                                    {step.scheduledDateStr}
                                  </span>
                                </div>
                                <div style={{ fontSize: '13px', fontWeight: 700 }}>
                                  {step.product}
                                </div>
                                <div
                                  style={{
                                    fontSize: '11px',
                                    color: 'hsl(var(--text-muted))',
                                    marginTop: '4px',
                                  }}
                                >
                                  {step.dose} • {step.via}
                                </div>
                              </div>
                            </div>
                          ))}
                        </div>
                      </div>
                    )}
                  </div>

                  {smartSchedule.length > 0 && (
                    <div
                      style={{
                        padding: '16px',
                        background: 'hsl(var(--brand)/0.1)',
                        border: '1px dashed hsl(var(--brand)/0.4)',
                        borderRadius: '12px',
                        display: 'flex',
                        gap: '12px',
                        marginTop: '8px',
                      }}
                    >
                      <CalendarCheck size={20} style={{ color: 'hsl(var(--brand))' }} />
                      <div>
                        <div
                          style={{
                            fontSize: '12px',
                            fontWeight: 800,
                            color: 'hsl(var(--text-main))',
                          }}
                        >
                          Impacto na Agenda
                        </div>
                        <div
                          style={{
                            fontSize: '12px',
                            color: 'hsl(var(--text-muted))',
                            marginTop: '2px',
                            lineHeight: '1.4',
                          }}
                        >
                          Ao confirmar, <strong>{smartSchedule.length} eventos sanitários</strong>{' '}
                          serão adicionados ao calendário oficial da fazenda para este{' '}
                          {targetType.toLowerCase()}.
                        </div>
                      </div>
                    </div>
                  )}
                </div>
              </motion.div>
            ) : isCreating ? (
              <motion.div
                key="create"
                initial={{ opacity: 0, x: 10 }}
                animate={{ opacity: 1, x: 0 }}
                exit={{ opacity: 0, x: -10 }}
              >
                <div style={{ marginBottom: '24px' }}>
                  <div
                    style={{
                      fontSize: '10px',
                      fontWeight: 900,
                      color: 'hsl(var(--brand))',
                      marginBottom: '4px',
                    }}
                  >
                    CONSTRUTOR
                  </div>
                  <h3 style={{ margin: 0, fontSize: '18px', fontWeight: 900 }}>
                    Novo Protocolo Sanitário
                  </h3>
                </div>

                <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
                  <div className="tauze-input-grid grid-col-2 animate-slide-up">
                    <div className="tauze-field-group">
                      <label className="tauze-label">Nome do Protocolo</label>
                      <input
                        type="text"
                        className="tauze-input"
                        value={newProtocol.name}
                        onChange={(e) => setNewProtocol({ ...newProtocol, name: e.target.value })}
                        placeholder="Ex: Vermifugação de Entrada"
                      />
                    </div>
                    <div className="tauze-field-group">
                      <label className="tauze-label">Categoria</label>
                      <SearchableSelect
                        value={newProtocol.category}
                        onChange={(val) => setNewProtocol({ ...newProtocol, category: val })}
                        options={[
                          { value: 'VACINAÇÃO', label: 'Vacinação' },
                          { value: 'SANIDADE', label: 'Sanidade/Vermifugação' },
                          { value: 'NUTRIÇÃO', label: 'Nutrição/Suplementação' },
                        ]}
                      />
                    </div>
                  </div>

                  <div style={{ marginTop: '12px' }}>
                    <div
                      style={{
                        display: 'flex',
                        justifyContent: 'space-between',
                        alignItems: 'center',
                        marginBottom: '12px',
                      }}
                    >
                      <span
                        style={{
                          fontSize: '10px',
                          fontWeight: 900,
                          color: 'hsl(var(--text-muted))',
                        }}
                      >
                        ETAPAS DO CRONOGRAMA
                      </span>
                      <button
                        type="button"
                        onClick={handleAddStep}
                        style={{
                          fontSize: '10px',
                          fontWeight: 900,
                          color: 'hsl(var(--brand))',
                          background: 'transparent',
                          border: 'none',
                          cursor: 'pointer',
                        }}
                      >
                        + ADICIONAR DIA
                      </button>
                    </div>

                    <div
                      style={{
                        overflowX: 'auto',
                        background: 'hsl(var(--bg-card))',
                        border: '1px solid hsl(var(--border))',
                        borderRadius: '12px',
                      }}
                    >
                      <table
                        style={{
                          width: '100%',
                          borderCollapse: 'collapse',
                          tableLayout: 'fixed',
                          minWidth: '550px',
                        }}
                      >
                        <thead>
                          <tr>
                            <th
                              style={{
                                textAlign: 'center',
                                padding: '12px 8px',
                                fontSize: '10px',
                                fontWeight: 800,
                                color: 'hsl(var(--text-muted))',
                                textTransform: 'uppercase',
                                borderBottom: '1px solid hsl(var(--border))',
                                width: '70px',
                              }}
                            >
                              Dia
                            </th>
                            <th
                              style={{
                                textAlign: 'left',
                                padding: '12px 8px',
                                fontSize: '10px',
                                fontWeight: 800,
                                color: 'hsl(var(--text-muted))',
                                textTransform: 'uppercase',
                                borderBottom: '1px solid hsl(var(--border))',
                                width: '220px',
                              }}
                            >
                              Medicamento
                            </th>
                            <th
                              style={{
                                textAlign: 'left',
                                padding: '12px 8px',
                                fontSize: '10px',
                                fontWeight: 800,
                                color: 'hsl(var(--text-muted))',
                                textTransform: 'uppercase',
                                borderBottom: '1px solid hsl(var(--border))',
                                width: '100px',
                              }}
                            >
                              Dose
                            </th>
                            <th
                              style={{
                                textAlign: 'left',
                                padding: '12px 8px',
                                fontSize: '10px',
                                fontWeight: 800,
                                color: 'hsl(var(--text-muted))',
                                textTransform: 'uppercase',
                                borderBottom: '1px solid hsl(var(--border))',
                                width: '130px',
                              }}
                            >
                              Via
                            </th>
                            <th
                              style={{
                                borderBottom: '1px solid hsl(var(--border))',
                                width: 'auto',
                              }}
                            />
                          </tr>
                        </thead>
                        <tbody>
                          {newProtocol.steps.map((step, idx) => (
                            <tr key={idx}>
                              <td
                                style={{
                                  padding: '8px',
                                  borderBottom: '1px solid hsl(var(--border)/0.5)',
                                }}
                              >
                                <input
                                  type="number"
                                  className="tauze-input"
                                  style={{ padding: '0 8px', height: '36px', textAlign: 'center' }}
                                  value={step.day}
                                  onChange={(e) => {
                                    const steps = [...newProtocol.steps];
                                    steps[idx].day = parseInt(e.target.value) || 0;
                                    setNewProtocol({ ...newProtocol, steps });
                                  }}
                                />
                              </td>
                              <td
                                style={{
                                  padding: '8px',
                                  borderBottom: '1px solid hsl(var(--border)/0.5)',
                                }}
                              >
                                <SearchableSelect
                                  value={(step as any).produto_id || step.product}
                                  onChange={(val) => {
                                    const steps = [...newProtocol.steps];
                                    // Produto digitado à mão (fora do cadastro) NÃO é um id: o texto ia
                                    // para produto_id e o RPC falhava com "invalid input syntax for type uuid".
                                    const doCadastro = availableProducts.find(
                                      (p) => p.value === val
                                    );
                                    (steps[idx] as any).produto_id = doCadastro ? val : null;
                                    steps[idx].product = doCadastro?.label || val;
                                    setNewProtocol({ ...newProtocol, steps });
                                  }}
                                  options={availableProducts}
                                  creatable={true}
                                  placeholder="Produto"
                                  height="36px"
                                />
                                {!(step as any).produto_id && (
                                  <div style={{ marginTop: '6px', fontSize: '11px' }}>
                                    <label style={{ display: 'flex', gap: '6px' }}>
                                      <input
                                        type="checkbox"
                                        checked={!!(step as any).sem_baixa}
                                        onChange={(e) => {
                                          const steps = [...newProtocol.steps];
                                          (steps[idx] as any).sem_baixa = e.target.checked;
                                          setNewProtocol({ ...newProtocol, steps });
                                        }}
                                      />
                                      Sem baixa de estoque
                                    </label>
                                    {(step as any).sem_baixa && (
                                      <input
                                        type="number"
                                        min={0}
                                        className="tauze-input"
                                        style={{ height: '30px', marginTop: '4px' }}
                                        placeholder="Carência de abate (dias)"
                                        value={(step as any).carencia_abate_dias ?? ''}
                                        onChange={(e) => {
                                          const steps = [...newProtocol.steps];
                                          (steps[idx] as any).carencia_abate_dias = e.target.value;
                                          setNewProtocol({ ...newProtocol, steps });
                                        }}
                                      />
                                    )}
                                  </div>
                                )}
                                <select
                                  className="tauze-input"
                                  style={{ height: '30px', marginTop: '6px', fontSize: '11px' }}
                                  value={(step as any).tipo || ''}
                                  onChange={(e) => {
                                    const steps = [...newProtocol.steps];
                                    (steps[idx] as any).tipo = e.target.value || undefined;
                                    setNewProtocol({ ...newProtocol, steps });
                                  }}
                                >
                                  <option value="">Natureza: pela categoria</option>
                                  {TIPOS_MANEJO.map((t) => (
                                    <option key={t.value} value={t.value}>
                                      {t.label}
                                    </option>
                                  ))}
                                </select>
                              </td>
                              <td
                                style={{
                                  padding: '8px',
                                  borderBottom: '1px solid hsl(var(--border)/0.5)',
                                }}
                              >
                                <input
                                  type="text"
                                  className="tauze-input"
                                  style={{ padding: '0 8px', height: '36px' }}
                                  placeholder="Ex: 2ml"
                                  value={step.dose}
                                  onChange={(e) => {
                                    const steps = [...newProtocol.steps];
                                    steps[idx].dose = e.target.value;
                                    setNewProtocol({ ...newProtocol, steps });
                                  }}
                                />
                              </td>
                              <td
                                style={{
                                  padding: '8px',
                                  borderBottom: '1px solid hsl(var(--border)/0.5)',
                                }}
                              >
                                <select
                                  className="tauze-input"
                                  style={{ height: '36px' }}
                                  value={step.via}
                                  onChange={(e) => {
                                    const steps = [...newProtocol.steps];
                                    steps[idx].via = e.target.value;
                                    setNewProtocol({ ...newProtocol, steps });
                                  }}
                                >
                                  <option value="Subcutânea">Subcutânea</option>
                                  <option value="Intramuscular">Intramuscular</option>
                                  <option value="Oral">Oral</option>
                                  <option value="Intravenosa">Intravenosa</option>
                                  <option value="Tópico">Tópico</option>
                                </select>
                              </td>
                              <td
                                style={{
                                  padding: '8px',
                                  borderBottom: '1px solid hsl(var(--border)/0.5)',
                                  textAlign: 'center',
                                }}
                              >
                                <button
                                  type="button"
                                  onClick={() => {
                                    const steps = newProtocol.steps.filter((_, i) => i !== idx);
                                    setNewProtocol({ ...newProtocol, steps });
                                  }}
                                  style={{
                                    background: 'transparent',
                                    border: 'none',
                                    color: '#ef4444',
                                    cursor: 'pointer',
                                    padding: '4px',
                                  }}
                                >
                                  <Trash2 size={16} />
                                </button>
                              </td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    </div>
                  </div>

                  <div className="tauze-field-group animate-slide-up" style={{ marginTop: '8px' }}>
                    <label className="tauze-label">Descrição do Protocolo</label>
                    <textarea
                      className="tauze-input"
                      value={newProtocol.description || ''}
                      onChange={(e) =>
                        setNewProtocol({ ...newProtocol, description: e.target.value })
                      }
                      placeholder="Descreva o objetivo deste protocolo (opcional)..."
                      rows={2}
                      style={{ resize: 'none' }}
                    />
                  </div>
                </div>
              </motion.div>
            ) : selectedProtocol ? (
              <motion.div
                key="details"
                initial={{ opacity: 0, x: 10 }}
                animate={{ opacity: 1, x: 0 }}
                exit={{ opacity: 0, x: -10 }}
              >
                <div
                  style={{
                    marginBottom: '24px',
                    display: 'flex',
                    justifyContent: 'space-between',
                    alignItems: 'flex-start',
                  }}
                >
                  <div>
                    <div
                      style={{
                        fontSize: '10px',
                        fontWeight: 900,
                        color: 'hsl(var(--brand))',
                        marginBottom: '4px',
                      }}
                    >
                      {selectedProtocol.category}
                    </div>
                    <h3 style={{ margin: 0, fontSize: '20px', fontWeight: 900 }}>
                      {selectedProtocol.name}
                    </h3>
                    {canWrite && (
                      <button
                        type="button"
                        onClick={() => {
                          setNewProtocol({
                            name: selectedProtocol.name || selectedProtocol.nome,
                            category: selectedProtocol.category || selectedProtocol.categoria,
                            description: selectedProtocol.description || '',
                            steps: selectedProtocol.steps || [],
                          });
                          setIsEditingId(selectedProtocol.id);
                          setIsCreating(true);
                        }}
                        className="glass-btn secondary"
                        style={{
                          padding: '6px 12px',
                          fontSize: '11px',
                          marginTop: '8px',
                          cursor: 'pointer',
                        }}
                      >
                        {selectedProtocol.id.startsWith('def-')
                          ? 'Copiar & Customizar'
                          : 'Editar Protocolo'}
                      </button>
                    )}
                  </div>
                  <div
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      gap: '4px',
                      fontSize: '11px',
                      fontWeight: 800,
                      color: 'hsl(var(--text-muted))',
                    }}
                  >
                    <Clock size={12} />
                    <span>{selectedProtocol.steps.length} ETAPAS</span>
                  </div>
                </div>

                <div
                  style={{
                    display: 'flex',
                    flexDirection: 'column',
                    gap: '0px',
                    marginTop: '16px',
                  }}
                >
                  <span
                    style={{
                      fontSize: '10px',
                      fontWeight: 900,
                      color: 'hsl(var(--text-muted))',
                      textTransform: 'uppercase',
                      marginBottom: '16px',
                    }}
                  >
                    Cronograma Padrão
                  </span>

                  <div style={{ position: 'relative', paddingLeft: '8px' }}>
                    {/* Linha da Timeline */}
                    {selectedProtocol.steps && selectedProtocol.steps.length > 0 && (
                      <div
                        style={{
                          position: 'absolute',
                          left: '26px',
                          top: '16px',
                          bottom: '24px',
                          width: '2px',
                          background: 'hsl(var(--border))',
                          zIndex: 0,
                        }}
                      />
                    )}

                    {selectedProtocol.steps && Array.isArray(selectedProtocol.steps) ? (
                      selectedProtocol.steps.map((step: any, idx: number) => (
                        <div
                          key={idx}
                          style={{
                            display: 'flex',
                            alignItems: 'flex-start',
                            gap: '16px',
                            position: 'relative',
                            zIndex: 1,
                            marginBottom: idx === selectedProtocol.steps.length - 1 ? 0 : '16px',
                          }}
                        >
                          <div
                            style={{
                              width: '38px',
                              height: '38px',
                              borderRadius: '12px',
                              background: 'white',
                              border: '2px solid hsl(var(--border))',
                              display: 'flex',
                              alignItems: 'center',
                              justifyContent: 'center',
                              fontSize: '12px',
                              fontWeight: 900,
                              color: 'hsl(var(--text-main))',
                            }}
                          >
                            D{step.day}
                          </div>
                          <div
                            style={{
                              flex: 1,
                              padding: '12px 16px',
                              borderRadius: '12px',
                              background: 'hsl(var(--bg-main)/0.3)',
                              border: '1px solid hsl(var(--border))',
                            }}
                          >
                            <div style={{ fontSize: '14px', fontWeight: 800 }}>{step.product}</div>
                            <div
                              style={{
                                fontSize: '12px',
                                color: 'hsl(var(--text-muted))',
                                fontWeight: 600,
                                marginTop: '2px',
                              }}
                            >
                              {step.dose} • {step.via || 'N/A'}
                            </div>
                          </div>
                        </div>
                      ))
                    ) : (
                      <div
                        style={{
                          padding: '20px',
                          textAlign: 'center',
                          color: 'hsl(var(--text-muted))',
                        }}
                      >
                        Nenhuma etapa configurada para este protocolo.
                      </div>
                    )}
                  </div>
                </div>
              </motion.div>
            ) : (
              <div
                style={{
                  height: '100%',
                  display: 'flex',
                  flexDirection: 'column',
                  alignItems: 'center',
                  justifyContent: 'center',
                  color: 'hsl(var(--text-muted))',
                  opacity: 0.5,
                }}
              >
                <ShieldCheck size={48} />
                <p style={{ fontWeight: 700, marginTop: '16px' }}>
                  Selecione um protocolo para detalhamento.
                </p>
              </div>
            )}
          </AnimatePresence>
        </div>
      </div>
    </SidePanel>
  );
};
