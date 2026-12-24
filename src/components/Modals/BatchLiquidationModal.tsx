import { concordar } from '../../lib/concordar';
import React, { useState, useEffect } from 'react';
import { calcularEncargos } from '../../utils/encargosFinanceiros';

import { CheckCircle2, Calendar, Landmark, DollarSign, AlertCircle, Percent } from 'lucide-react';
import { CampoMoeda } from '../../components/Form/CampoNumero';
import { SidePanel } from '../Layout/SidePanel';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import toast from 'react-hot-toast';
import { DateInput } from '../../components/Form/DateInput';
import { SearchableSelect } from '../Forms/SearchableSelect';
import { getTodayStr, formatDateBR } from '../../utils/date';
import { baixarTitulos, baixarParcial, traduzirErroFinanceiro } from '../../pages/Finance/titulos';
import { calcularBaixa } from '../../utils/baixaTitulo';

interface BatchLiquidationModalProps {
  isOpen: boolean;
  onClose: () => void;
  onSuccess: () => void;
  selectedIds: (string | number)[];
  type: 'payable' | 'receivable';
  title?: string;
  subtitle?: string;
}

interface TituloResumo {
  id: string;
  descricao: string | null;
  valor_total: number;
  valor_original?: number | null;
  valor_pago?: number | null;
  data_vencimento: string;
  status: string;
}

interface ContaResumo {
  id: string;
  banco: string;
  descricao: string | null;
  saldo_atual: number;
  limite_credito: number | null;
}

const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const num = (s: string) => {
  const n = Number(String(s).replace(',', '.'));
  return Number.isFinite(n) && n > 0 ? n : 0;
};
/** Vazio = "quitar o saldo"; senão o número digitado (0 vira erro no cálculo). */
const numOuNulo = (s: string) => {
  if (String(s).trim() === '') {
    return null;
  }
  const n = Number(String(s).replace(',', '.'));
  return Number.isFinite(n) ? n : 0;
};

/**
 * Baixa (liquidação) de títulos. A baixa é feita no servidor: grava o pagamento/recebimento, o
 * lançamento no extrato da conta e o novo saldo na mesma operação.
 */
export const BatchLiquidationModal: React.FC<BatchLiquidationModalProps> = ({
  isOpen,
  onClose,
  onSuccess,
  selectedIds,
  type,
  title,
  subtitle,
}) => {
  const { activeTenantId } = useTenant();
  const isPayable = type === 'payable';
  const [contas, setContas] = useState<ContaResumo[]>([]);
  const [titulos, setTitulos] = useState<TituloResumo[]>([]);
  const [loading, setLoading] = useState(false);
  const [carregando, setCarregando] = useState(false);
  const [contaId, setContaId] = useState('');
  const [data, setData] = useState(getTodayStr());
  const [juros, setJuros] = useState('');
  const [desconto, setDesconto] = useState('');
  const [valorPago, setValorPago] = useState('');

  const chaveUltimaConta = `fin_ultima_conta_${activeTenantId}`;

  useEffect(() => {
    if (!isOpen || !activeTenantId || selectedIds.length === 0) {
      return;
    }
    let ativo = true;
    queueMicrotask(async () => {
      setCarregando(true);
      setData(getTodayStr());
      setJuros('');
      setDesconto('');
      setValorPago('');
      const tabela = isPayable ? 'contas_pagar' : 'contas_receber';
      const [tit, cts] = await Promise.all([
        supabase
          .from(tabela)
          .select('id, descricao, valor_total, valor_original, valor_pago, data_vencimento, status')
          .eq('tenant_id', activeTenantId)
          .in('id', selectedIds as string[]),
        supabase
          .from('contas_bancarias')
          .select('id, banco, descricao, saldo_atual, limite_credito')
          .eq('tenant_id', activeTenantId)
          .neq('ativa', false)
          .order('banco'),
      ]);
      if (!ativo) {
        return;
      }
      setTitulos((tit.data as TituloResumo[]) || []);
      const lista = (cts.data as ContaResumo[]) || [];
      setContas(lista);
      const ultima = localStorage.getItem(chaveUltimaConta);
      setContaId(lista.find((c) => c.id === ultima)?.id || (lista.length === 1 ? lista[0].id : ''));
      setCarregando(false);
    });
    return () => {
      ativo = false;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, activeTenantId, selectedIds.join(','), type]);

  const unico = titulos.length === 1;
  const totalBruto = titulos.reduce((acc, t) => acc + Number(t.valor_total || 0), 0);
  const j = unico ? num(juros) : 0;
  const d = unico ? num(desconto) : 0;
  // Um título só: "Valor pago agora" (vazio = quitar o saldo). Vários: cada um é quitado pelo saldo.
  const calc = unico
    ? calcularBaixa({
        saldo: totalBruto,
        valorPago: numOuNulo(valorPago),
        juros: j,
        desconto: d,
      })
    : null;
  const totalFinal = calc ? calc.dinheiro : Math.round((totalBruto + j - d) * 100) / 100;
  const conta = contas.find((c) => c.id === contaId);
  const saldoApos = conta
    ? Number(conta.saldo_atual || 0) + (isPayable ? -totalFinal : totalFinal)
    : null;
  const limite = Number(conta?.limite_credito || 0);
  const naoAbertos = titulos.filter((t) => String(t.status).toUpperCase() !== 'PENDENTE');

  const handleBatchLiquidation = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    if (titulos.length === 0 || naoAbertos.length > 0) {
      return toast.error('Há título que não está em aberto. Atualize a lista e tente de novo.');
    }
    if (!contaId) {
      return toast.error('Selecione a conta bancária (ou caixa) da baixa.');
    }
    if (!data) {
      return toast.error('Informe a data da baixa.');
    }
    if (data > getTodayStr()) {
      return toast.error('A data da baixa não pode ser futura.');
    }
    if (calc?.erro) {
      return toast.error(calc.erro);
    }
    if (!(totalFinal > 0)) {
      return toast.error('O valor da baixa deve ser maior que zero.');
    }

    setLoading(true);
    try {
      const { error } =
        calc && calc.parcial
          ? await baixarParcial({
              tipo: type,
              id: titulos[0].id,
              contaId,
              data,
              valorPrincipal: calc.principal,
              jurosMulta: j,
              desconto: d,
            })
          : await baixarTitulos({
              tipo: type,
              ids: titulos.map((t) => t.id),
              contaId,
              data,
              jurosMulta: j,
              desconto: d,
            });
      if (error) {
        throw error;
      }
      localStorage.setItem(chaveUltimaConta, contaId);
      toast.success(
        calc && calc.parcial
          ? `${isPayable ? 'Pagamento' : 'Recebimento'} parcial de ${brl(totalFinal)}. Ficam ${brl(calc.restante)} em aberto.`
          : concordar(
              `${titulos.length} título(s) ${isPayable ? 'pago(s)' : 'recebido(s)'} — ${brl(totalFinal)}.`
            )
      );
      onSuccess();
      onClose();
    } catch (err) {
      console.error('Batch liquidation error:', err);
      toast.error(traduzirErroFinanceiro(err));
    } finally {
      setLoading(false);
    }
  };

  const cor = isPayable ? '#ef4444' : '#10b981';

  return (
    <SidePanel
      size="large"
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleBatchLiquidation}
      title={title || (isPayable ? 'Pagar título' : 'Receber título')}
      subtitle={subtitle || concordar(`Liquidando ${selectedIds.length} título(s) selecionado(s).`)}
      icon={CheckCircle2}
      loading={loading || carregando}
      submitLabel={isPayable ? 'Confirmar pagamento' : 'Confirmar recebimento'}
    >
      <section className="tauze-form-section">
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Landmark size={14} /> {isPayable ? 'Pago com a conta' : 'Recebido na conta'} *
            </label>
            <SearchableSelect
              value={contaId}
              onChange={(v: string) => setContaId(v)}
              options={[
                {
                  value: '',
                  label: contas.length
                    ? 'Selecione a conta...'
                    : 'Cadastre uma conta em Contas Bancárias',
                },
                ...contas.map((c) => ({
                  value: c.id,
                  label: `${c.descricao || c.banco} (${c.banco}) — ${brl(Number(c.saldo_atual || 0))}`,
                })),
              ]}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Data {isPayable ? 'do pagamento' : 'do recebimento'} *
            </label>
            <DateInput
              className="tauze-input"
              type="date"
              value={data}
              onChange={(e) => setData(e.target.value)}
            />
          </div>
        </div>

        {unico && (
          <div className="tauze-field-group" style={{ marginTop: '16px' }}>
            <label className="tauze-label">
              <DollarSign size={14} />{' '}
              {isPayable ? 'Valor pago agora (R$)' : 'Valor recebido agora (R$)'}
            </label>
            <CampoMoeda
              className="tauze-input"
              min="0"
              placeholder={`Deixe em branco para ${isPayable ? 'pagar' : 'receber'} tudo (${brl(Math.max(0, totalBruto - d))})`}
              value={valorPago}
              onChange={(e) => setValorPago(e.target.value)}
            />
            <small style={{ color: 'hsl(var(--text-muted))' }}>
              Se for menos que o saldo, o resto continua em aberto e você baixa depois.
            </small>
          </div>
        )}

        {unico && (
          <div className="tauze-input-grid grid-col-2" style={{ marginTop: '16px' }}>
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Percent size={14} /> Juros / multa (R$)
              </label>
              {(() => {
                const t = titulos[0];
                const enc = t
                  ? calcularEncargos(totalBruto, t.data_vencimento, data)
                  : { dias: 0, total: 0, multa: 0, juros: 0 };
                return enc.total > 0 ? (
                  <button
                    type="button"
                    className="glass-btn secondary"
                    style={{ alignSelf: 'flex-start', marginBottom: 6 }}
                    title={concordar(
                      `Multa 2% (${brl(enc.multa)}) + juros 1% a.m. pro rata (${brl(enc.juros)}), ${enc.dias} dia(s) de atraso`
                    )}
                    onClick={() => setJuros(String(enc.total))}
                  >
                    Calcular encargos: {brl(enc.total)} ({enc.dias} d de atraso)
                  </button>
                ) : null;
              })()}
              <CampoMoeda
                className="tauze-input"
                min="0"
                placeholder="0,00"
                value={juros}
                onChange={(e) => setJuros(e.target.value)}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Percent size={14} /> Desconto (R$)
              </label>
              <CampoMoeda
                className="tauze-input"
                min="0"
                placeholder="0,00"
                value={desconto}
                onChange={(e) => setDesconto(e.target.value)}
              />
            </div>
          </div>
        )}
      </section>

      {titulos.length > 0 && (
        <section className="tauze-form-section">
          <div
            style={{
              borderRadius: 12,
              border: '1px solid hsl(var(--border))',
              overflow: 'hidden',
              fontSize: 12,
            }}
          >
            {titulos.slice(0, 6).map((t) => (
              <div
                key={t.id}
                style={{
                  display: 'flex',
                  justifyContent: 'space-between',
                  gap: 12,
                  padding: '8px 14px',
                  borderBottom: '1px solid hsl(var(--border))',
                }}
              >
                <span style={{ fontWeight: 600 }}>
                  {t.descricao || 'Sem descrição'}{' '}
                  <span style={{ color: 'hsl(var(--text-muted))', fontWeight: 500 }}>
                    · vence {formatDateBR(t.data_vencimento)}
                  </span>
                </span>
                <span style={{ fontWeight: 700 }}>
                  {Number(t.valor_pago || 0) > 0
                    ? `Parcial: ${brl(Number(t.valor_total))} de ${brl(Number(t.valor_original ?? t.valor_total))}`
                    : brl(Number(t.valor_total))}
                </span>
              </div>
            ))}
            {titulos.length > 6 && (
              <div style={{ padding: '8px 14px', color: 'hsl(var(--text-muted))' }}>
                {concordar(`e mais ${titulos.length - 6} título(s)`)}
              </div>
            )}
          </div>
        </section>
      )}

      <section className="tauze-form-section">
        <div
          style={{
            padding: 16,
            borderRadius: 12,
            background: 'hsl(var(--bg-main))',
            border: '1px solid hsl(var(--border))',
            display: 'flex',
            justifyContent: 'space-between',
            alignItems: 'center',
          }}
        >
          <div>
            <div
              style={{
                fontSize: 11,
                fontWeight: 800,
                color: 'hsl(var(--text-muted))',
              }}
            >
              Valor total a {isPayable ? 'pagar' : 'receber'}
            </div>
            <div style={{ fontSize: 22, fontWeight: 900, color: cor }}>
              {carregando ? 'Calculando...' : brl(Math.max(0, totalFinal))}
            </div>
            {calc && calc.parcial && !calc.erro && (
              <div style={{ fontSize: 11, color: 'hsl(var(--text-muted))' }}>
                Baixa parcial: ficam {brl(calc.restante)} em aberto no título.
              </div>
            )}
            {calc?.erro && (
              <div style={{ fontSize: 11, color: '#ef4444', fontWeight: 600 }}>{calc.erro}</div>
            )}
            {unico && (j > 0 || d > 0) && (
              <div style={{ fontSize: 11, color: 'hsl(var(--text-muted))' }}>
                {brl(totalBruto)} {j > 0 ? `+ ${brl(j)} juros/multa ` : ''}
                {d > 0 ? `− ${brl(d)} desconto` : ''}
              </div>
            )}
          </div>
          <DollarSign size={26} style={{ color: cor, opacity: 0.25 }} />
        </div>

        {conta && saldoApos !== null && (
          <div style={{ marginTop: 10, fontSize: 12, color: 'hsl(var(--text-muted))' }}>
            Saldo da conta: <strong>{brl(Number(conta.saldo_atual || 0))}</strong> → depois da
            baixa:{' '}
            <strong style={{ color: saldoApos < 0 ? '#ef4444' : undefined }}>
              {brl(saldoApos)}
            </strong>
          </div>
        )}
        {isPayable && saldoApos !== null && saldoApos < 0 && (
          <div
            style={{
              marginTop: 10,
              padding: '10px 14px',
              borderRadius: 10,
              background: 'hsl(var(--warning)/0.1)',
              border: '1px solid hsl(var(--warning)/0.25)',
              fontSize: 12,
              display: 'flex',
              gap: 8,
              alignItems: 'center',
            }}
          >
            <AlertCircle size={14} />
            <span>
              A conta ficará negativa
              {limite > 0 ? ` (limite de crédito cadastrado: ${brl(limite)})` : ''}. A baixa será
              registrada mesmo assim.
            </span>
          </div>
        )}
        {naoAbertos.length > 0 && (
          <div style={{ marginTop: 10, fontSize: 12, color: '#ef4444', fontWeight: 600 }}>
            {concordar(
              `${naoAbertos.length} título(s) selecionado(s) não estão em aberto — feche e selecione de novo.`
            )}
          </div>
        )}
        <p style={{ margin: '12px 0 0', fontSize: 11, color: 'hsl(var(--text-muted))' }}>
          A baixa entra no extrato da conta. Se foi lançada por engano, use “Estornar” no título.
        </p>
      </section>
    </SidePanel>
  );
};
