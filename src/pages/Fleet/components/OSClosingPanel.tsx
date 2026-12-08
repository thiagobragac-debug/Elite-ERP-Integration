import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { Calendar, DollarSign, Wrench, Check, Gauge, User } from 'lucide-react';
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
  finalCost: number;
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

/**
 * Fechamento da OS. O componente é montado com `key={order.id}` pela tela, então cada OS abre
 * com os próprios valores (antes o custo final nascia sempre em 0, porque o estado era criado
 * quando ainda não havia OS selecionada).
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

  const [finalCost, setFinalCost] = useState<string>(String(order?.custo ?? 0));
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

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    const custo = Number(finalCost);
    if (finalCost === '' || !Number.isFinite(custo) || custo < 0) {
      toast.error('Informe o custo final da ordem de serviço (zero ou mais).');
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
      finalCost: custo,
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

        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <DollarSign size={14} /> Custo total final (R$)
            </label>
            <input
              type="number"
              step="0.01"
              min="0"
              className="tauze-input"
              value={finalCost}
              onChange={(e) => setFinalCost(e.target.value)}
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

          <div className="tauze-field-group">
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
