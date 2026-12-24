import React, { useState } from 'react';
import { CampoMoeda, CampoNumero } from '../../../components/Form/CampoNumero';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { Calendar, DollarSign, Wrench, Check, Gauge, User, Package } from 'lucide-react';
import { getTodayStr } from '../../../utils/date';
import {
  ContaPagarCampos,
  ResumoTitulo,
  contaPagarInicial,
  faltaNaContaPagar,
  type DadosContaPagar,
} from '../../../components/Forms/ContaPagarCampos';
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
  maoObraPropriaHoras: number | null;
  maoObraPropriaValorHora: number | null;
  mecanico: string;
  paradaInicio: string | null;
  paradaFim: string | null;
  closingDate: string;
  /** leitura final do horímetro/hodômetro; null quando não informada */
  horometroFinal: number | null;
  responsavel: string;
  /** quando informado, a conclusão também gera a conta a pagar (peças/serviços de fora + mão de obra) */
  contaPagar: DadosContaPagar | null;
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
/** O servidor guarda o instante em UTC; o campo datetime-local mostra e recebe o horário do aparelho. */
export const paraCampoLocal = (iso: string | null | undefined): string => {
  if (!iso) {
    return '';
  }
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) {
    return '';
  }
  const p = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}T${p(d.getHours())}:${p(d.getMinutes())}`;
};

export const paraInstante = (campoLocal: string): string | null => {
  if (!campoLocal) {
    return null;
  }
  const d = new Date(campoLocal);
  return Number.isNaN(d.getTime()) ? null : d.toISOString();
};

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
  const [horasProprias, setHorasProprias] = useState<string>(
    order?.mao_obra_propria_horas != null ? String(order.mao_obra_propria_horas) : ''
  );
  const [valorHora, setValorHora] = useState<string>(
    order?.mao_obra_propria_valor_hora != null ? String(order.mao_obra_propria_valor_hora) : ''
  );
  const [mecanico, setMecanico] = useState<string>(order?.mecanico || '');
  const [paradaInicio, setParadaInicio] = useState<string>(paraCampoLocal(order?.parada_inicio));
  const [paradaFim, setParadaFim] = useState<string>(paraCampoLocal(order?.parada_fim));
  const [closingDate, setClosingDate] = useState<string>(getTodayStr());
  const [horometroFinal, setHorometroFinal] = useState<string>(
    order?.valor_medidor !== null && order?.valor_medidor !== undefined
      ? String(Math.max(Number(order.valor_medidor), leituraAtual))
      : leituraAtual > 0
        ? String(leituraAtual)
        : ''
  );
  const [responsavel, setResponsavel] = useState<string>(order?.responsavel || '');
  // conta a pagar: o que é devido a terceiros (as peças do almoxarifado já foram pagas na compra)
  const tituloExistente = order?.contas_pagar || null;
  // null = ainda não mexeu: vem marcado quando há peça ou serviço de fora (a mão de obra pode ser da fazenda)
  const [escolheuTitulo, setEscolheuTitulo] = useState<boolean | null>(null);
  const gerarTitulo = escolheuTitulo ?? Number(pecasFora) > 0;
  const [contaPagar, setContaPagar] = useState<DadosContaPagar>(
    contaPagarInicial(order?.fornecedor_id)
  );

  if (!order) {
    return null;
  }

  const valorDeFora = (Number(pecasFora) || 0) + (Number(maoObra) || 0);
  const custoProprio =
    Math.round((Number(horasProprias) || 0) * (Number(valorHora) || 0) * 100) / 100;
  const total = pecasEstoque + valorDeFora + custoProprio;
  const tituloPago = String(tituloExistente?.status || '').toUpperCase() === 'PAGO';

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    const fora = Number(pecasFora === '' ? 0 : pecasFora);
    const mo = Number(maoObra === '' ? 0 : maoObra);
    if (!Number.isFinite(fora) || fora < 0 || !Number.isFinite(mo) || mo < 0) {
      toast.error('Os custos da ordem de serviço não podem ser negativos.');
      return;
    }
    const hp = horasProprias === '' ? null : Number(horasProprias);
    const vh = valorHora === '' ? null : Number(valorHora);
    if (
      (hp !== null && (!Number.isFinite(hp) || hp < 0)) ||
      (vh !== null && (!Number.isFinite(vh) || vh < 0))
    ) {
      toast.error('As horas e o valor/hora da mão de obra da fazenda não podem ser negativos.');
      return;
    }
    if (paradaInicio && paradaFim && paradaFim < paradaInicio) {
      toast.error('O fim da parada não pode ser antes do início.');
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
    // serviço de dias atrás leva a leitura daquele dia, que é menor que a de hoje
    if (leitura !== null && leitura < leituraAtual && closingDate === getTodayStr()) {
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
    const comTitulo = gerarTitulo && !tituloExistente && fora + mo > 0;
    if (comTitulo) {
      const falta = faltaNaContaPagar(contaPagar, 'a oficina ou o fornecedor');
      if (falta) {
        toast.error(falta);
        return;
      }
    }
    onConfirm({
      orderId: order.id,
      custoPecasExternas: fora,
      custoMaoObra: mo,
      maoObraPropriaHoras: hp,
      maoObraPropriaValorHora: vh,
      mecanico: mecanico.trim(),
      paradaInicio: paraInstante(paradaInicio),
      paradaFim: paraInstante(paradaFim),
      closingDate,
      horometroFinal: leitura,
      responsavel: responsavel.trim(),
      contaPagar: comTitulo ? contaPagar : null,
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
            <CampoMoeda
              min="0"
              className="tauze-input"
              value={pecasFora}
              disabled={tituloPago}
              onChange={(e) => setPecasFora(e.target.value)}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <DollarSign size={14} /> Mão de obra de terceiros (R$)
            </label>
            <CampoMoeda
              min="0"
              className="tauze-input"
              value={maoObra}
              disabled={tituloPago}
              onChange={(e) => setMaoObra(e.target.value)}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">Mecânico da fazenda: horas</label>
            <CampoNumero
              casas={1}
              min="0"
              className="tauze-input"
              value={horasProprias}
              disabled={tituloPago}
              onChange={(e) => setHorasProprias(e.target.value)}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">Mecânico da fazenda: R$/hora</label>
            <CampoMoeda
              min="0"
              className="tauze-input"
              value={valorHora}
              disabled={tituloPago}
              onChange={(e) => setValorHora(e.target.value)}
            />
            <small>Custo próprio: {brl(custoProprio)} (não gera conta a pagar)</small>
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">Quem executou</label>
            <input
              className="tauze-input"
              value={mecanico}
              onChange={(e) => setMecanico(e.target.value)}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">Máquina parada de</label>
            <input
              type="datetime-local"
              className="tauze-input"
              value={paradaInicio}
              onChange={(e) => setParadaInicio(e.target.value)}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">até</label>
            <input
              type="datetime-local"
              className="tauze-input"
              value={paradaFim}
              onChange={(e) => setParadaFim(e.target.value)}
            />
          </div>
          <div className="tauze-field-hint" style={{ gridColumn: '1 / -1' }}>
            O início é preenchido quando a máquina entra na oficina; sem o fim, vale a conclusão. Se
            a máquina não parou, deixe os dois em branco.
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
              <Gauge size={14} />{' '}
              {unidade === 'km' ? 'Hodômetro final (km)' : 'Horímetro final (h)'}
            </label>
            <CampoNumero
              casas={1}
              min="0"
              className="tauze-input"
              placeholder={unidade === 'km' ? 'Ex: 45.500' : 'Ex: 1.250,5'}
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

        {/* ── Conta a pagar ── */}
        <div
          style={{
            marginTop: '20px',
            padding: '14px 16px',
            borderRadius: '12px',
            border: '1px solid hsl(var(--border))',
          }}
        >
          {tituloExistente ? (
            <div style={{ fontSize: '13px', display: 'flex', flexDirection: 'column', gap: '6px' }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: '8px', fontWeight: 700 }}>
                Conta a pagar desta OS <ResumoTitulo titulo={tituloExistente} />
              </div>
              <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                {tituloPago
                  ? 'Já paga no Financeiro: os valores de fora e a mão de obra ficam travados. Para mudar, estorne o pagamento.'
                  : `Em aberto no Financeiro. Ao concluir, o valor do título passa a ser ${brl(valorDeFora)}.`}
              </span>
            </div>
          ) : valorDeFora > 0 ? (
            <>
              <label
                style={{
                  display: 'flex',
                  alignItems: 'flex-start',
                  gap: '10px',
                  cursor: 'pointer',
                  marginBottom: gerarTitulo ? '16px' : 0,
                }}
              >
                <input
                  type="checkbox"
                  checked={gerarTitulo}
                  onChange={(e) => setEscolheuTitulo(e.target.checked)}
                  style={{
                    width: '18px',
                    height: '18px',
                    marginTop: '2px',
                    accentColor: 'hsl(var(--brand))',
                  }}
                />
                <span style={{ display: 'flex', flexDirection: 'column' }}>
                  <span style={{ fontWeight: 700, fontSize: '14px' }}>
                    Gerar conta a pagar de {brl(valorDeFora)}
                  </span>
                  <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                    Para oficina ou fornecedor de fora. Entra no Financeiro como &quot;Manutenção de
                    Frota&quot;, no centro de custo desta máquina. Desmarque só se já foi lançado no
                    Financeiro ou se a mão de obra é da própria fazenda.
                  </span>
                </span>
              </label>
              {gerarTitulo && (
                <ContaPagarCampos
                  valor={contaPagar}
                  onChange={setContaPagar}
                  rotuloFornecedor="Oficina / fornecedor"
                  comDocumento
                />
              )}
            </>
          ) : (
            <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
              Sem valor de fora nem mão de obra: esta OS não gera conta a pagar.
            </span>
          )}
        </div>
      </section>
    </SidePanel>
  );
};
