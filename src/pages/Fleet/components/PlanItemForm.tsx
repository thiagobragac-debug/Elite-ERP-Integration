import React, { useState } from 'react';
import { CampoNumero } from '../../../components/Form/CampoNumero';
import toast from 'react-hot-toast';
import { CalendarClock, Check, Gauge, Truck, Wrench, Calendar } from 'lucide-react';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { getTodayStr } from '../../../utils/date';
import { medidorAtual, usaKm, type ItemPlano } from '../../../utils/manutencaoFrota';
import type { DadosItemPlano } from '../hooks/usePreventivePlan';

interface PlanItemFormProps {
  isOpen: boolean;
  /** item em edição; null = serviço novo */
  item: ItemPlano | null;
  maquinas: any[];
  onClose: () => void;
  onSubmit: (d: DadosItemPlano) => void;
  isSaving: boolean;
}

type UnidadeTempo = 'dias' | 'meses';

/** dias gravados → o que mostrar no formulário (múltiplo de 30 vira meses) */
const separaTempo = (dias?: number | null): { valor: string; unidade: UnidadeTempo } =>
  !dias
    ? { valor: '', unidade: 'meses' }
    : dias % 30 === 0
      ? { valor: String(dias / 30), unidade: 'meses' }
      : { valor: String(dias), unidade: 'dias' };

/**
 * Serviço do plano preventivo de uma máquina. A tela monta com `key`, então cada abertura parte
 * do item escolhido. Intervalo pelo medidor (na unidade da máquina) e/ou por tempo: vence o que
 * chegar primeiro.
 */
export const PlanItemForm: React.FC<PlanItemFormProps> = ({
  isOpen,
  item,
  maquinas,
  onClose,
  onSubmit,
  isSaving,
}) => {
  const tempoInicial = separaTempo(item?.intervalo_dias);
  const [maquinaId, setMaquinaId] = useState<string>(item?.maquina_id || '');
  const [descricao, setDescricao] = useState<string>(item?.descricao || '');
  const [intervaloMedidor, setIntervaloMedidor] = useState<string>(
    item?.intervalo_medidor ? String(item.intervalo_medidor) : ''
  );
  const [tempo, setTempo] = useState<string>(tempoInicial.valor);
  const [unidadeTempo, setUnidadeTempo] = useState<UnidadeTempo>(tempoInicial.unidade);
  const [ultimoMedidor, setUltimoMedidor] = useState<string>(
    item ? String(item.ultimo_medidor ?? 0) : ''
  );
  const [ultimaData, setUltimaData] = useState<string>(item?.ultima_data || '');

  const maquina = maquinas.find((m) => m.id === maquinaId);
  const emKm = item ? item.usa_km : usaKm(maquina?.tipo_medidor);
  const un = emKm ? 'km' : 'h';
  const leituraAtual = item ? Number(item.medidor_atual || 0) : medidorAtual(maquina);

  const escolheMaquina = (id: string) => {
    setMaquinaId(id);
    const m = maquinas.find((x) => x.id === id);
    // serviço novo: a contagem parte da leitura de hoje, até o usuário dizer outra coisa
    if (!item && m) {
      setUltimoMedidor(String(medidorAtual(m)));
      setUltimaData(getTodayStr());
    }
  };

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (!maquinaId) {
      toast.error('Selecione a máquina.');
      return;
    }
    if (!descricao.trim()) {
      toast.error('Informe o serviço (ex.: troca de óleo do motor).');
      return;
    }
    const im = intervaloMedidor === '' ? null : Number(intervaloMedidor);
    const t = tempo === '' ? null : Number(tempo);
    if ((im !== null && !(im > 0)) || (t !== null && !(t > 0 && Number.isInteger(t)))) {
      toast.error('Os intervalos precisam ser maiores que zero (o de tempo, um número inteiro).');
      return;
    }
    if (im === null && t === null) {
      toast.error(`Informe o intervalo do serviço: em ${un}, por tempo, ou os dois.`);
      return;
    }
    if (item?.revisao_base && im === null) {
      toast.error(`A revisão geral precisa de intervalo em ${un}.`);
      return;
    }
    const um = ultimoMedidor === '' ? 0 : Number(ultimoMedidor);
    // negativa só a que o sistema calculou: serviço feito antes da troca do medidor
    if (!Number.isFinite(um) || (um < 0 && um !== Number(item?.ultimo_medidor))) {
      toast.error('A leitura da última realização é inválida.');
      return;
    }
    if (um > leituraAtual) {
      toast.error(
        `A leitura da última realização (${um.toLocaleString('pt-BR')} ${un}) é maior que a atual da máquina (${leituraAtual.toLocaleString('pt-BR')} ${un}).`
      );
      return;
    }
    if (ultimaData && ultimaData > getTodayStr()) {
      toast.error('A data da última realização não pode estar no futuro.');
      return;
    }
    onSubmit({
      id: item?.id,
      maquina_id: maquinaId,
      descricao: descricao.trim(),
      intervalo_medidor: im,
      intervalo_dias: t === null ? null : unidadeTempo === 'meses' ? t * 30 : t,
      ultimo_medidor: um,
      ultima_data: ultimaData || null,
    });
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      title={item ? 'Editar serviço do plano' : 'Novo serviço do plano'}
      subtitle="Manutenção preventiva periódica de uma máquina."
      icon={CalendarClock}
      loading={isSaving}
      submitLabel={item ? 'Salvar alterações' : 'Incluir no plano'}
      iconSubmit={Check}
    >
      <section className="tauze-form-section" style={{ marginBottom: 0 }}>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">
              <Truck size={14} /> Máquina
            </label>
            {item ? (
              <input className="tauze-input" value={item.maquina_nome} readOnly disabled />
            ) : (
              <SearchableSelect
                value={maquinaId}
                onChange={(v: any) => escolheMaquina(v)}
                options={maquinas.map((m) => ({ value: m.id, label: m.nome }))}
                placeholder="Selecione a máquina..."
              />
            )}
          </div>

          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">
              <Wrench size={14} /> Serviço
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Ex.: Troca de óleo do motor e filtro"
              value={descricao}
              readOnly={!!item?.revisao_base}
              disabled={!!item?.revisao_base}
              onChange={(e) => setDescricao(e.target.value)}
            />
            {item?.revisao_base && (
              <div
                className="tauze-field-hint"
                style={{ fontSize: '11px', color: 'hsl(var(--text-muted))', marginTop: '6px' }}
              >
                A revisão geral acompanha o cadastro da máquina: mudar o intervalo aqui muda lá.
              </div>
            )}
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Gauge size={14} /> A cada ({un})
            </label>
            <CampoNumero
              className="tauze-input"
              casas={0}
              min="0"
              placeholder={emKm ? 'Ex.: 10.000' : 'Ex.: 250'}
              value={intervaloMedidor}
              onChange={(e) => setIntervaloMedidor(e.target.value)}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Ou a cada (tempo)
            </label>
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '8px' }}>
              <CampoNumero
                className="tauze-input"
                casas={0}
                min="0"
                placeholder="Ex.: 6"
                value={tempo}
                onChange={(e) => setTempo(e.target.value)}
              />
              <SearchableSelect
                value={unidadeTempo}
                onChange={(v: any) => setUnidadeTempo(v)}
                options={[
                  { value: 'meses', label: 'meses' },
                  { value: 'dias', label: 'dias' },
                ]}
              />
            </div>
          </div>

          <div
            className="tauze-field-hint"
            style={{ gridColumn: '1 / -1', fontSize: '12px', color: 'hsl(var(--text-muted))' }}
          >
            Preencha um intervalo ou os dois. Com os dois, vence o que chegar primeiro — útil para
            máquina que roda pouco e vence por tempo.
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Gauge size={14} /> Última realização ({un})
            </label>
            <CampoNumero
              className="tauze-input"
              casas={1}
              min={Number(item?.ultimo_medidor) < 0 ? undefined : 0}
              value={ultimoMedidor}
              onChange={(e) => setUltimoMedidor(e.target.value)}
            />
            <div
              className="tauze-field-hint"
              style={{ fontSize: '11px', color: 'hsl(var(--text-muted))', marginTop: '6px' }}
            >
              Leitura atual da máquina: {leituraAtual.toLocaleString('pt-BR')} {un}.
              {Number(item?.ultimo_medidor) < 0 &&
                ' O número negativo indica serviço feito antes da troca do medidor.'}
            </div>
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Data da última realização
            </label>
            <input
              className="tauze-input"
              type="date"
              max={getTodayStr()}
              value={ultimaData}
              onChange={(e) => setUltimaData(e.target.value)}
            />
          </div>
        </div>
      </section>
    </SidePanel>
  );
};
