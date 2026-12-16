import React, { useState, useEffect } from 'react';
import { TIPOS_MANEJO_FORM } from '../../../constants/sanidade';
import {
  Scale,
  HeartPulse,
  Calendar,
  FileText,
  Hash,
  Stethoscope,
  Activity,
  AlertCircle,
  Sparkles,
} from 'lucide-react';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { DateInput } from '../../../components/Form/DateInput';
import { STATUS_SEM_PESAGEM } from '../../../utils/zootecnia';
import toast from 'react-hot-toast';
import {
  salvarManejoSanitario,
  salvarPesagens,
  type HealthItem,
  type PesagemRow,
} from '../../../lib/offlineJobHandlers';
/** Faixa aceita pelo banco (chk_pesagens_peso_faixa). */
const PESO_MIN_KG = 5;
const PESO_MAX_KG = 1500;
const parsePesoKg = (raw: unknown): number =>
  parseFloat(
    String(raw ?? '')
      .trim()
      .replace(',', '.')
  );

interface QuickManejoModalProps {
  isOpen: boolean;
  onClose: () => void;
  animals: any[];
  activeTenantId: string;
  activeFarmId: string;
  insertPayload: any;
  onSuccess: () => void;
}

export const QuickManejoModal: React.FC<QuickManejoModalProps> = ({
  isOpen,
  onClose,
  animals: animaisRecebidos,
  activeTenantId,
  activeFarmId,
  insertPayload,
  onSuccess,
}) => {
  // Animal baixado (vendido, morto, abatido, descartado…) não recebe pesagem nem manejo.
  // O servidor recusa evento posterior à saída; o filtro daqui evita montar o manejo à toa.
  const animals = React.useMemo(
    () =>
      (animaisRecebidos || []).filter((a) => !STATUS_SEM_PESAGEM.includes(String(a?.status ?? ''))),
    [animaisRecebidos]
  );
  // Chave estável: o pai (ex.: dossiê) recria o array a cada render e isso zerava o peso digitado.
  const animalIdsKey = animals.map((a) => a.id).join(',');
  const [activeTab, setActiveTab] = useState<'PESO' | 'SANIDADE'>('PESO');
  const [isSubmitting, setIsSubmitting] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  // States for Weighing (Pesagem)
  const [weightData, setWeightData] = useState(() => ({
    peso: '',
    data_pesagem: new Date(Date.now() - new Date().getTimezoneOffset() * 60000)
      .toISOString()
      .split('T')[0],
    observacao: '',
  }));

  // Pesagem em LOTE: um peso por animal (antes o mesmo peso era gravado para todos).
  const [pesosPorAnimal, setPesosPorAnimal] = useState<Record<string, string>>({});
  const [linhaErro, setLinhaErro] = useState<Record<string, string>>({});

  // States for Sanitary (Sanidade)
  const [healthData, setHealthData] = useState(() => ({
    tipo: 'vacina',
    data_manejo: new Date(Date.now() - new Date().getTimezoneOffset() * 60000)
      .toISOString()
      .split('T')[0],
    titulo: '',
    produto: '',
    produto_id: '' as string,
    produto_custo_medio: 0 as number,
    dose: '',
    via_aplicacao: 'IM',
    local_aplicacao: '',
    carencia_dias: '0',
    lote_produto: '',
    validade_produto: '',
    observacao: '',
    status: 'REALIZADO',
  }));

  // Products from inventory
  const [availableProducts, setAvailableProducts] = useState<any[]>([]);
  const [depositos, setDepositos] = useState<Array<{ id: string; nome: string }>>([]);
  const [depositoId, setDepositoId] = useState('');

  // Reset forms on open/change animal
  useEffect(() => {
    if (isOpen && animals && animals.length > 0) {
      // eslint-disable-next-line react-hooks/set-state-in-effect
      setErrorMsg(null);
      // Se for apenas 1 animal, pré-preenche o peso. Em lote, cada animal tem o seu campo (em branco).

      setPesosPorAnimal({});
      setLinhaErro({});
      const defaultPeso =
        animals.length === 1 && animals[0].peso_atual ? animals[0].peso_atual.toString() : '';
      setWeightData({
        peso: defaultPeso,
        data_pesagem: new Date(Date.now() - new Date().getTimezoneOffset() * 60000)
          .toISOString()
          .split('T')[0],
        observacao: '',
      });
      setHealthData({
        tipo: 'vacina',
        data_manejo: new Date(Date.now() - new Date().getTimezoneOffset() * 60000)
          .toISOString()
          .split('T')[0],
        titulo: '',
        produto: '',
        produto_id: '',
        produto_custo_medio: 0,
        dose: '',
        via_aplicacao: 'IM',
        local_aplicacao: '',
        carencia_dias: '0',
        lote_produto: '',
        validade_produto: '',
        observacao: '',
        status: 'REALIZADO',
      });

      // SAN-13: depósitos ativos da fazenda para escolher de onde baixa o estoque.
      setDepositoId('');
      let dq = supabase
        .from('depositos')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .eq('status', 'ativo')
        .is('deleted_at', null);
      if (activeFarmId) {
        dq = dq.or(`fazenda_id.eq.${activeFarmId},fazenda_id.is.null`);
      }
      dq.order('created_at').then(({ data }) => {
        setDepositos((data as Array<{ id: string; nome: string }>) ?? []);
      });

      // Fetch products from inventory (storable, with custo_medio)
      supabase
        .from('produtos')
        .select('id, nome, unidade, custo_medio')
        .eq('tenant_id', activeTenantId)
        .eq('is_storable', true)
        .is('deleted_at', null)
        .order('nome')
        .then(({ data }) => {
          if (data) {
            setAvailableProducts(data);
          }
        });
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, animalIdsKey, activeTenantId]);

  if (!isOpen || !animals || animals.length === 0) {
    return null;
  }

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (activeTab === 'PESO') {
      await handleWeightSubmit();
    } else {
      await handleHealthSubmit();
    }
  };

  const handleWeightSubmit = async () => {
    const hojeLocal = new Date(Date.now() - new Date().getTimezoneOffset() * 60000)
      .toISOString()
      .split('T')[0];
    if (weightData.data_pesagem && weightData.data_pesagem > hojeLocal) {
      setErrorMsg('A data da pesagem não pode estar no futuro.');
      return;
    }

    const emLote = animals.length > 1;
    // Peso de cada animal (lote: lista individual; animal único: campo único).
    const pesoDe = (anim: any): number =>
      parsePesoKg(emLote ? pesosPorAnimal[anim.id] : weightData.peso);
    const erros: Record<string, string> = {};
    const aGravar = animals.filter((anim) => {
      const bruto = emLote ? pesosPorAnimal[anim.id] : weightData.peso;
      if (bruto == null || String(bruto).trim() === '') {
        return false; // em lote, linha em branco = animal não pesado agora
      }
      const v = pesoDe(anim);
      if (isNaN(v) || v < PESO_MIN_KG || v > PESO_MAX_KG) {
        erros[anim.id] = `Informe um peso entre ${PESO_MIN_KG} e ${PESO_MAX_KG} kg`;
      }
      return true;
    });
    setLinhaErro(erros);

    if (aGravar.length === 0) {
      setErrorMsg(
        emLote
          ? 'Digite o peso de pelo menos um animal da lista.'
          : 'Por favor, insira um peso válido maior que zero.'
      );
      return;
    }
    if (Object.keys(erros).length > 0) {
      const primeiro = animals.find((a) => erros[a.id]);
      setErrorMsg(
        `Corrija os pesos destacados (${Object.keys(erros).length} animal(is)). O peso deve estar entre ${PESO_MIN_KG} e ${PESO_MAX_KG} kg.`
      );
      if (primeiro) {
        document.getElementById(`qm-peso-${animals.indexOf(primeiro)}`)?.focus();
      }
      return;
    }

    setIsSubmitting(true);
    setErrorMsg(null);

    try {
      const payloads = aGravar.map((anim) => ({
        animal_id: anim.id,
        peso: pesoDe(anim),
        data_pesagem: weightData.data_pesagem,
        observacao:
          weightData.observacao ||
          (animals.length > 1 ? 'Manejo Rápido em Lote' : 'Registrado via Manejo Rápido'),
        ...insertPayload,
        // Em modo Multi-Fazenda/global, insertPayload.fazenda_id vem null —
        // cai pro fazenda_id do próprio animal em vez de gravar sem fazenda.
        fazenda_id: insertPayload.fazenda_id || (anim as any).fazenda_id || null,
      }));

      // Sem sinal a pesagem fica guardada neste aparelho e é enviada quando a conexão voltar.
      const destino = await salvarPesagens(payloads as unknown as PesagemRow[], {
        brincos: Object.fromEntries(aGravar.map((a) => [a.id, String(a.brinco ?? '')])),
      });
      if (destino === 'queued') {
        toast(
          `📵 Sem conexão: ${payloads.length} pesagem(ns) guardada(s) neste aparelho. Serão enviadas automaticamente quando o sinal voltar.`,
          { duration: 9000 }
        );
      }

      onSuccess();
      onClose();
    } catch (err: any) {
      console.error('Erro ao salvar pesagem rápida:', err);
      const msg: string = err?.message || '';
      setErrorMsg(
        /chk_pesagens_peso_faixa/i.test(msg)
          ? `O banco recusou um dos pesos: use valores entre ${PESO_MIN_KG} e ${PESO_MAX_KG} kg.`
          : err?.code === '23505' || /duplicate key|ux_pesagens/i.test(msg)
            ? 'Algum animal já tem pesagem nesta data. Escolha outra data ou remova-o da lista.'
            : msg || 'Erro inesperado ao registrar pesagem.'
      );
    } finally {
      setIsSubmitting(false);
    }
  };

  const handleHealthSubmit = async () => {
    if (!healthData.titulo) {
      setErrorMsg('Por favor, informe o título/descrição do manejo.');
      return;
    }
    if (!healthData.produto_id) {
      setErrorMsg('Por favor, selecione o produto do estoque.');
      return;
    }
    if (
      healthData.status !== 'PENDENTE' &&
      healthData.validade_produto &&
      healthData.validade_produto < healthData.data_manejo
    ) {
      setErrorMsg('Frasco vencido: a validade é anterior à data do manejo.');
      return;
    }
    // Sem dose o estoque baixava 1 unidade POR ANIMAL (300 cabeças = 300 frascos).
    // Vale também para o agendado: a confirmação depois usa esta mesma dose (SAN-02).
    if (!/\d/.test(healthData.dose || '')) {
      setErrorMsg('Informe a dose por animal (ex.: 5 ml, 1 ml/50 kg).');
      return;
    }

    setIsSubmitting(true);
    setErrorMsg(null);

    try {
      // Mesma RPC transacional da tela de Sanidade: grava o manejo, o custo por animal
      // e a BAIXA DE ESTOQUE (convertendo a dose p/ a unidade do cadastro do produto),
      // com carência de abate herdada do produto e validações no servidor. Antes este
      // caminho inseria direto nas tabelas: não baixava estoque e, se o custo falhasse,
      // só dava console.error (manejo gravado sem custo).
      const porFazenda = new Map<string, any[]>();
      for (const anim of animals) {
        const fazendaId = (insertPayload.fazenda_id ||
          (anim as any).fazenda_id ||
          activeFarmId) as string;
        const itemPayload = {
          animal_id: anim.id,
          tipo: healthData.tipo,
          titulo: healthData.titulo,
          data_manejo: healthData.data_manejo,
          produto: healthData.produto,
          produto_id: healthData.produto_id,
          deposito_id: depositoId || undefined,
          dose: healthData.dose || null,
          via_aplicacao: healthData.via_aplicacao || null,
          local_aplicacao: healthData.local_aplicacao || null,
          carencia_abate_dias: parseInt(healthData.carencia_dias) || 0,
          lote_produto: healthData.lote_produto.trim() || undefined,
          validade_produto: healthData.validade_produto || undefined,
          observacao:
            healthData.observacao ||
            (animals.length > 1 ? 'Manejo Rápido em Lote' : 'Registrado via Manejo Rápido'),
          status: healthData.status,
        };
        porFazenda.set(fazendaId, [...(porFazenda.get(fazendaId) || []), itemPayload]);
      }

      let guardados = 0;
      for (const [fazendaId, itensPorAnimal] of porFazenda) {
        // SAN-13: vários animais do mesmo manejo = UMA linha de sanidade e UM movimento de estoque.
        const itens: Record<string, unknown>[] =
          itensPorAnimal.length > 1
            ? [
                {
                  ...itensPorAnimal[0],
                  animal_id: undefined,
                  animal_ids: itensPorAnimal.map((i) => i.animal_id),
                },
              ]
            : itensPorAnimal;
        // eslint-disable-next-line no-await-in-loop
        const destino = await salvarManejoSanitario(itens as HealthItem[], {
          tenantId: activeTenantId,
          fazendaId,
        });
        if (destino === 'queued') {
          guardados += itensPorAnimal.length;
        }
      }
      if (guardados > 0) {
        toast(
          `📵 Sem conexão: manejo de ${guardados} animal(is) guardado neste aparelho. Será enviado automaticamente quando o sinal voltar (o estoque só baixa no envio).`,
          { duration: 9000 }
        );
      }

      onSuccess();
      onClose();
    } catch (err: any) {
      console.error('Erro ao salvar manejo sanitário rápido:', err);
      setErrorMsg(err.message || 'Erro inesperado ao registrar manejo sanitário.');
    } finally {
      setIsSubmitting(false);
    }
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      title="Manejo Rápido"
      subtitle={
        animals.length === 1
          ? `Registrar evento zootécnico para o animal #${animals[0].brinco}`
          : `Registrar evento em lote para ${animals.length} animais selecionados`
      }
      icon={Activity}
      loading={isSubmitting}
      submitLabel={activeTab === 'PESO' ? 'Registrar Pesagem' : 'Registrar Manejo Sanitário'}
      size="medium"
    >
      {/* Segmented Control */}
      <div className="tauze-field-group" style={{ gridColumn: 'span 2', marginBottom: '8px' }}>
        <div className="tauze-segmented-control">
          <button
            type="button"
            className={`segment-item ${activeTab === 'PESO' ? 'active' : ''}`}
            onClick={() => {
              setActiveTab('PESO');
              setErrorMsg(null);
            }}
            style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', gap: '8px' }}
          >
            <Scale size={16} />
            Pesagem
          </button>
          <button
            type="button"
            className={`segment-item ${activeTab === 'SANIDADE' ? 'active' : ''}`}
            onClick={() => {
              setActiveTab('SANIDADE');
              setErrorMsg(null);
            }}
            style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', gap: '8px' }}
          >
            <HeartPulse size={16} />
            Sanitário
          </button>
        </div>
      </div>

      {errorMsg && (
        <div
          style={{
            gridColumn: 'span 2',
            display: 'flex',
            alignItems: 'flex-start',
            gap: '10px',
            background: '#fef2f2',
            border: '1px solid #fecaca',
            color: '#dc2626',
            padding: '12px 16px',
            borderRadius: '12px',
            fontSize: '13px',
            fontWeight: 600,
            marginBottom: '8px',
          }}
        >
          <AlertCircle size={18} style={{ flexShrink: 0, marginTop: '2px' }} />
          <span>{errorMsg}</span>
        </div>
      )}

      {activeTab === 'PESO' ? (
        <div className="form-grid">
          {animals.length > 1 && (
            <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
              <label className="tauze-label">
                <Scale size={14} /> Peso de cada animal (kg)
              </label>
              <div
                style={{
                  maxHeight: '300px',
                  overflowY: 'auto',
                  border: '1px solid hsl(var(--border))',
                  borderRadius: '12px',
                }}
              >
                {animals.map((anim, i) => (
                  <div
                    key={anim.id}
                    style={{
                      display: 'grid',
                      gridTemplateColumns: '1fr 140px',
                      alignItems: 'center',
                      gap: '10px',
                      padding: '8px 12px',
                      borderBottom: '1px solid hsl(var(--border) / 0.5)',
                    }}
                  >
                    <div>
                      <div style={{ fontWeight: 800, fontSize: '13px' }}>#{anim.brinco}</div>
                      {anim.peso_atual ? (
                        <div style={{ fontSize: '10px', color: 'hsl(var(--text-muted))' }}>
                          último peso: {Number(anim.peso_atual).toFixed(1)} kg
                        </div>
                      ) : null}
                    </div>
                    <div>
                      <input
                        id={`qm-peso-${i}`}
                        className="tauze-input"
                        type="number"
                        step="0.1"
                        inputMode="decimal"
                        placeholder="kg"
                        value={pesosPorAnimal[anim.id] ?? ''}
                        disabled={isSubmitting}
                        autoFocus={i === 0}
                        onChange={(e) => {
                          const v = e.target.value;
                          setPesosPorAnimal((prev) => ({ ...prev, [anim.id]: v }));
                          setLinhaErro((prev) => {
                            if (!prev[anim.id]) {
                              return prev;
                            }
                            const { [anim.id]: _removido, ...resto } = prev;
                            return resto;
                          });
                        }}
                        onKeyDown={(e) => {
                          if (e.key === 'Enter' || e.key === 'ArrowDown') {
                            // Enter avança para o próximo animal (não envia o painel).
                            e.preventDefault();
                            const prox = document.getElementById(
                              `qm-peso-${i + 1}`
                            ) as HTMLInputElement | null;
                            if (prox) {
                              prox.focus();
                              prox.select();
                            }
                          } else if (e.key === 'ArrowUp') {
                            e.preventDefault();
                            (
                              document.getElementById(`qm-peso-${i - 1}`) as HTMLInputElement | null
                            )?.focus();
                          }
                        }}
                        style={{
                          textAlign: 'right',
                          fontWeight: 800,
                          borderColor: linhaErro[anim.id] ? '#ef4444' : undefined,
                        }}
                      />
                      {linhaErro[anim.id] && (
                        <div
                          role="alert"
                          style={{
                            fontSize: '10px',
                            fontWeight: 800,
                            color: '#ef4444',
                            marginTop: '2px',
                          }}
                        >
                          {linhaErro[anim.id]}
                        </div>
                      )}
                    </div>
                  </div>
                ))}
              </div>
              <span
                style={{
                  fontSize: '11px',
                  color: 'hsl(var(--text-muted))',
                  marginTop: '4px',
                  display: 'block',
                }}
              >
                Enter avança para o próximo animal. Animais deixados em branco não recebem pesagem.
              </span>
            </div>
          )}

          {animals.length === 1 && (
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Scale size={14} /> Peso Atual (kg)
              </label>
              <div style={{ position: 'relative', display: 'flex', alignItems: 'center' }}>
                <input
                  className="tauze-input"
                  type="number"
                  step="0.01"
                  placeholder="0.00"
                  value={weightData.peso}
                  onChange={(e) => setWeightData({ ...weightData, peso: e.target.value })}
                  required={animals.length === 1}
                  disabled={isSubmitting}
                  style={{ paddingRight: '48px', fontSize: '16px', fontWeight: 800 }}
                  autoFocus
                />
                <span
                  style={{
                    position: 'absolute',
                    right: '16px',
                    fontSize: '12px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-muted))',
                    background: 'rgba(0, 0, 0, 0.05)',
                    padding: '4px 8px',
                    borderRadius: '6px',
                    pointerEvents: 'none',
                  }}
                >
                  kg
                </span>
              </div>
            </div>
          )}

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Data da Pesagem
            </label>
            <DateInput
              className="tauze-input"
              type="date"
              value={weightData.data_pesagem}
              onChange={(e) => setWeightData({ ...weightData, data_pesagem: e.target.value })}
              required
              disabled={isSubmitting}
            />
          </div>

          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <FileText size={14} /> Observação
            </label>
            <textarea
              className="tauze-input"
              placeholder="Ex: Animal calmo, pesagem de rotina..."
              value={weightData.observacao}
              onChange={(e) => setWeightData({ ...weightData, observacao: e.target.value })}
              disabled={isSubmitting}
              rows={3}
            />
          </div>
        </div>
      ) : (
        <div className="form-grid">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Stethoscope size={14} /> Tipo de Manejo
            </label>
            <SearchableSelect
              value={healthData.tipo}
              onChange={(val) => setHealthData({ ...healthData, tipo: val })}
              disabled={isSubmitting}
              options={TIPOS_MANEJO_FORM.filter((t) => t.value !== 'cirurgia').map((t) => ({
                value: t.value,
                label: t.label,
              }))}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Data do Manejo
            </label>
            <DateInput
              className="tauze-input"
              type="date"
              value={healthData.data_manejo}
              onChange={(e) => setHealthData({ ...healthData, data_manejo: e.target.value })}
              required
              disabled={isSubmitting}
            />
          </div>

          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <FileText size={14} /> Título / Descrição
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Ex: Vacinação contra Febre Aftosa"
              value={healthData.titulo}
              onChange={(e) => setHealthData({ ...healthData, titulo: e.target.value })}
              required
              disabled={isSubmitting}
            />
          </div>

          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <Sparkles size={14} /> Fármaco / Produto (Estoque)
            </label>
            <SearchableSelect
              value={healthData.produto_id}
              onChange={(val: string) => {
                const prod = availableProducts.find((p) => p.id === val);
                if (prod) {
                  setHealthData({
                    ...healthData,
                    produto_id: prod.id,
                    produto: prod.nome,
                    produto_custo_medio: Number(prod.custo_medio || 0),
                  });
                }
              }}
              options={availableProducts.map((p) => ({
                value: p.id,
                label: `${p.nome} (${p.unidade || 'UN'}) — R$ ${Number(p.custo_medio || 0).toFixed(2)}/un`,
              }))}
              placeholder="Selecione o produto do estoque..."
              disabled={isSubmitting}
            />
            {depositos.length > 1 && (
              <div style={{ marginTop: '8px' }}>
                <label className="tauze-label">Depósito de onde baixa o estoque</label>
                <SearchableSelect
                  value={depositoId}
                  onChange={(v: string) => setDepositoId(v)}
                  options={[
                    { value: '', label: 'Padrão da fazenda' },
                    ...depositos.map((d) => ({ value: d.id, label: d.nome })),
                  ]}
                  placeholder="Padrão da fazenda"
                  disabled={isSubmitting}
                />
              </div>
            )}
            {healthData.produto_custo_medio > 0 && (
              <div
                style={{ fontSize: '10px', color: '#10b981', fontWeight: 700, marginTop: '4px' }}
              >
                ✅ Custo unitário: R$ {Number(healthData.produto_custo_medio).toFixed(2)}
              </div>
            )}
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Hash size={14} /> Dose {animals.length > 1 ? 'por animal' : ''}
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Ex: 2 ml"
              value={healthData.dose}
              onChange={(e) => setHealthData({ ...healthData, dose: e.target.value })}
              disabled={isSubmitting}
            />
            {animals.length > 1 && healthData.dose && /\d/.test(healthData.dose) && (
              <div
                style={{
                  fontSize: '10px',
                  color: 'hsl(var(--text-muted))',
                  fontWeight: 700,
                  marginTop: '4px',
                }}
              >
                {`× ${animals.length} animais: o estoque baixa a dose de cada animal (total ≈ ${(
                  (parseFloat(
                    healthData.dose.replace(',', '.').match(/\d+(?:\.\d+)?/)?.[0] || '0'
                  ) || 0) * animals.length
                ).toLocaleString('pt-BR', { maximumFractionDigits: 3 })} na unidade da dose).`}
              </div>
            )}
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Hash size={14} /> Lote do frasco
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Ex: L2406-A"
              maxLength={60}
              value={healthData.lote_produto}
              onChange={(e) => setHealthData({ ...healthData, lote_produto: e.target.value })}
              disabled={isSubmitting}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Hash size={14} /> Validade do frasco
            </label>
            <input
              className="tauze-input"
              type="date"
              value={healthData.validade_produto}
              onChange={(e) => setHealthData({ ...healthData, validade_produto: e.target.value })}
              disabled={isSubmitting}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Activity size={14} /> Via de Aplicação
            </label>
            <SearchableSelect
              value={healthData.via_aplicacao}
              onChange={(val) => setHealthData({ ...healthData, via_aplicacao: val })}
              disabled={isSubmitting}
              options={[
                { value: 'IM', label: 'Intramuscular (IM)' },
                { value: 'SC', label: 'Subcutânea (SC)' },
                { value: 'ORAL', label: 'Oral' },
                { value: 'TOPICO', label: 'Tópico' },
                { value: 'IV', label: 'Intravenosa (IV)' },
              ]}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <AlertCircle size={14} /> Carência (Dias)
            </label>
            <input
              className="tauze-input"
              type="number"
              min="0"
              placeholder="0"
              value={healthData.carencia_dias}
              onChange={(e) => setHealthData({ ...healthData, carencia_dias: e.target.value })}
              disabled={isSubmitting}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Hash size={14} /> Local de Aplicação
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Ex: Tábua do pescoço"
              value={healthData.local_aplicacao}
              onChange={(e) => setHealthData({ ...healthData, local_aplicacao: e.target.value })}
              disabled={isSubmitting}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Activity size={14} /> Status
            </label>
            <SearchableSelect
              value={healthData.status}
              onChange={(val) => setHealthData({ ...healthData, status: val })}
              disabled={isSubmitting}
              options={[
                { value: 'REALIZADO', label: 'Realizado' },
                { value: 'PENDENTE', label: 'Pendente' },
              ]}
            />
          </div>

          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <FileText size={14} /> Observações
            </label>
            <textarea
              className="tauze-input"
              placeholder="Ex: Aplicação tranquila..."
              value={healthData.observacao}
              onChange={(e) => setHealthData({ ...healthData, observacao: e.target.value })}
              disabled={isSubmitting}
              rows={2}
            />
          </div>
        </div>
      )}

      <style>{`
        .tauze-segmented-control {
          display: flex;
          background: hsl(var(--bg-main));
          padding: 6px;
          border-radius: 16px;
          gap: 6px;
          border: 1px solid hsl(var(--border));
          width: 100%;
        }

        .segment-item {
          flex: 1;
          padding: 12px;
          font-size: 12px;
          font-weight: 800;
          color: hsl(var(--text-muted));
          border-radius: 12px;
          transition: all 0.2s;
          background: transparent;
          border: none;
          cursor: pointer;
        }

        .segment-item.active {
          background: hsl(var(--bg-card));
          color: hsl(var(--brand));
          box-shadow: var(--shadow-md);
        }

        [data-theme='dark'] .segment-item.active {
          background: hsl(var(--bg-card));
          color: hsl(var(--brand));
        }
      `}</style>
    </SidePanel>
  );
};
