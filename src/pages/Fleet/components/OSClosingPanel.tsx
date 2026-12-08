import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { Calendar, DollarSign, Wrench, Check, Gauge, User, Package } from 'lucide-react';
import { getTodayStr } from '../../../utils/date';
import {
  formatarMedidor,
  medidorAtual,
  rotuloTipoOS,
  tipoOS,
  unidadeMedidor,
} from '../../../utils/manutencaoFrota';

export interface OSClosingData {
  orderId: string;
  /** peças, materiais e serviços comprados fora (R$) */
  custoPecasExternas: number;
  /** mão de obra (R$) */
  custoMaoObra: number;
  closingDate: string;
  /** leitura final do horímetro/hodômetro; null quando não informada */
  horometroFinal: number | null;
  responsavel: string;
}

interface OSClosingPanelProps {
  isOpen: boolean;
  order: any;
  onClose: () => void;
  onConfirm: (data: OSClosingData) => void;
  isSaving: boolean;
}

const brl = (n: number) => n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/**
 * Fechamento da OS. O componente é montado com `key={order.id}` pela tela, então cada OS abre
 * com os próprios valores (antes o custo final nascia sempre em 0, porque o estado era criado
 * quando ainda não havia OS selecionada).
 *
 * O custo final tem três parcelas: as peças do almoxarifado (já baixadas do estoque pela OS, só
 * leitura aqui), o que foi comprado fora e a mão de obra. O total é somado pelo servidor.
 */
export const OSClosingPanel: React.FC<OSClosingPanelProps> = ({
  isOpen,
  order,
  onClose,
  onConfirm,
  isSaving,
}) => {
  const maquina = order?.maquinas;
  const unidade = unidadeMedidor(maquina);
  const leituraAtual = medidorAtual(maquina);
  const preventiva = tipoOS(order?.tipo) === 'preventiva';
  const pecasEstoque = Number(order?.custo_pecas_estoque || 0);

  const [pecasFora, setPecasFora] = useState<string>(
    String(order?.custo_pecas_externas ?? Math.max(Number(order?.custo || 0) - pecasEstoque, 0))
  );
  const [maoObra, setMaoObra] = useState<string>(String(order?.custo_mao_obra ?? 0));
  const [closingDate, setClosingDate] = useState<string>(getTodayStr());
  const [horometroFinal, setHorometroFinal] = useState<string>(
    order?.valor_medidor !== null && order?.valor_medidor !== undefined
      ? String(Math.max(Number(order.valor_medidor), leituraAtual))
      : leituraAtual > 0
        ? String(leituraAtual)
        : ''
  );
  const [responsavel, setResponsavel] = useState<string>(order?.responsavel || '');

  if (!order) {
    return null;
  }

  const total = pecasEstoque + (Number(pecasFora) || 0) + (Number(maoObra) || 0);

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    const fora = Number(pecasFora === '' ? 0 : pecasFora);
    const mo = Number(maoObra === '' ? 0 : maoObra);
    if (!Number.isFinite(fora) || fora < 0 || !Number.isFinite(mo) || mo < 0) {
      toast.error('Os custos da ordem de serviço não podem ser negativos.');
      return;
    }
    if (!closingDate) {
      toast.error('Informe a data de conclusão.');
      return;
    }
    if (order.data_inicio && closingDate < String(order.data_inicio).slice(0, 10)) {
      toast.error('A data de conclusão não pode ser anterior à data de início da OS.');
      return;
    }
    if (closingDate > getTodayStr()) {
      toast.error('A data de conclusão não pode estar no futuro.');
      return;
    }
    const leitura = horometroFinal === '' ? null : Number(horometroFinal);
    if (leitura !== null && (!Number.isFinite(leitura) || leitura < 0)) {
      toast.error('A leitura do medidor é inválida.');
      return;
    }
    if (leitura !== null && leitura < leituraAtual) {
      toast.error(
        `A leitura final (${formatarMedidor(leitura, unidade)}) é menor que a atual da máquina (${formatarMedidor(leituraAtual, unidade)}).`
      );
      return;
    }
    if (preventiva && leitura === null) {
      toast.error(
        'Informe a leitura do medidor: é dela que o sistema conta o intervalo até a próxima revisão.'
      );
      return;
    }
    if (!responsavel.trim()) {
      toast.error('Informe o responsável pelo serviço.');
      return;
    }
    onConfirm({
      orderId: order.id,
      custoPecasExternas: fora,
      custoMaoObra: mo,
      closingDate,
      horometroFinal: leitura,
      responsavel: responsavel.trim(),
    });
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      title="Concluir ordem de serviço"
      subtitle={`${maquina?.nome || 'Máquina'} · ${rotuloTipoOS(order.tipo)}`}
      icon={Wrench}
      loading={isSaving}
      submitLabel="Concluir OS"
      iconSubmit={Check}
    >
      <section className="tauze-form-section" style={{ marginBottom: 0 }}>
        <p style={{ margin: '0 0 20px', fontSize: '13px', color: 'hsl(var(--text-muted))' }}>
          {order.descricao || 'Sem descrição.'}
        </p>

        <div
          style={{
            display: 'flex',
            justifyContent: 'space-between',
            alignItems: 'center',
            gap: '16px',
            padding: '14px 16px',
            marginBottom: '20px',
            borderRadius: '12px',
            border: '1px solid hsl(var(--border))',
            background: 'hsl(var(--bg-main))',
          }}
        >
          <div style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
            <div style={{ display: 'flex', alignItems: 'center', gap: '6px' }}>
              <Package size={14} /> Peças do almoxarifado: <strong>{brl(pecasEstoque)}</strong>
            </div>
            <div style={{ marginTop: '4px' }}>
              {pecasEstoque > 0
                ? 'Já baixadas do estoque. Para mudar, edite a OS antes de concluir.'
                : 'Nenhuma peça do estoque lançada nesta OS.'}
            </div>
          </div>
          <div style={{ textAlign: 'right' }}>
            <div
              style={{
                fontSize: '11px',
                fontWeight: 700,
                color: 'hsl(var(--text-muted))',
                textTransform: 'uppercase',
              }}
            >
              Custo final
            </div>
            <div style={{ fontSize: '20px', fontWeight: 900, color: '#3b82f6' }}>{brl(total)}</div>
          </div>
        </div>

        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <DollarSign size={14} /> Peças e serviços de fora (R$)
            </label>
            <input
              type="number"
              step="0.01"
              min="0"
              className="tauze-input"
              value={pecasFora}
              onChange={(e) => setPecasFora(e.target.value)}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <DollarSign size={14} /> Mão de obra (R$)
            </label>
            <input
              type="number"
              step="0.01"
              min="0"
              className="tauze-input"
              value={maoObra}
              onChange={(e) => setMaoObra(e.target.value)}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Data de conclusão
            </label>
            <input
              type="date"
              className="tauze-input"
              value={closingDate}
              max={getTodayStr()}
              onChange={(e) => setClosingDate(e.target.value)}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Gauge size={14} /> {unidade === 'km' ? 'Hodômetro final (km)' : 'Horímetro final (h)'}
            </label>
            <input
              type="number"
              step="0.1"
              min="0"
              className="tauze-input"
              placeholder={unidade === 'km' ? 'Ex: 45500' : 'Ex: 1250,5'}
              value={horometroFinal}
              onChange={(e) => setHorometroFinal(e.target.value)}
            />
            <div
              className="tauze-field-hint"
              style={{ fontSize: '11px', color: 'hsl(var(--text-muted))', marginTop: '6px' }}
            >
              Leitura atual da máquina: {formatarMedidor(leituraAtual, unidade)}.
              {preventiva && ' A próxima revisão passa a contar a partir desta leitura.'}
            </div>
          </div>

          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">
              <User size={14} /> Responsável / oficina
            </label>
            <input
              type="text"
              className="tauze-input"
              placeholder="Quem executou o serviço"
              value={responsavel}
              onChange={(e) => setResponsavel(e.target.value)}
            />
          </div>
        </div>
      </section>
    </SidePanel>
  );
};
