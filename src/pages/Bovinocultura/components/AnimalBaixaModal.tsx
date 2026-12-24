import { concordar } from '../../../lib/concordar';
import React, { useMemo, useState } from 'react';
import { Calendar, AlertTriangle, type LucideIcon } from 'lucide-react';
import { IconeObito } from './IconesCampo';
import { SidePanel } from '../../../components/Layout/SidePanel';
import toast from 'react-hot-toast';
import {
  enfileirarOuExecutar,
  novaChave,
  type BaixaPayload,
} from '../../../lib/offlineJobHandlers';
import { getTodayStr } from '../../../utils/date';
import {
  MAX_BAIXA_POR_OPERACAO,
  TIPOS_BAIXA,
  animalPodeReceberBaixa,
  type TipoBaixa,
} from '../../../utils/animalUtils';
import { numeroBr } from '../../../utils/numeroDigitado';

// o painel pede um ícone do lucide; o nosso aceita o mesmo `size`
const icone = IconeObito as unknown as LucideIcon;

interface AnimalBaixaModalProps {
  isOpen: boolean;
  onClose: () => void;
  /** Animais escolhidos (linha, seleção em massa ou todo o filtro). */
  animals: { id: string; brinco?: string; status?: string; data_nascimento?: string | null }[];
  activeTenantId: string;
  onSuccess: (baixados: number) => void;
}

const CAUSAS_MORTE = [
  'Doença / enfermidade',
  'Acidente',
  'Picada de cobra',
  'Raio',
  'Intoxicação',
  'Problema no parto',
  'Timpanismo',
  'Predador',
  'Causa desconhecida',
];

const fmtBR = (iso: string) => new Date(`${iso}T00:00:00`).toLocaleDateString('pt-BR');

export const AnimalBaixaModal: React.FC<AnimalBaixaModalProps> = ({
  isOpen,
  onClose,
  animals,
  activeTenantId,
  onSuccess,
}) => {
  const [tipo, setTipo] = useState<TipoBaixa>('MORTE');
  const [data, setData] = useState(getTodayStr());
  const [causa, setCausa] = useState('');
  const [observacao, setObservacao] = useState('');
  const [peso, setPeso] = useState('');
  const [valor, setValor] = useState('');
  const [documento, setDocumento] = useState('');
  const [salvando, setSalvando] = useState(false);
  const [erro, setErro] = useState<string | null>(null);
  // Uma chave por confirmação: reenviar (rede caiu depois de gravar) não baixa duas vezes.
  const [chave, setChave] = useState<string>(novaChave);

  // Reabre limpo a cada abertura (ajuste de estado durante a renderização, sem efeito)
  const [abertoAntes, setAbertoAntes] = useState(false);
  if (abertoAntes !== isOpen) {
    setAbertoAntes(isOpen);
    if (isOpen) {
      setTipo('MORTE');
      setData(getTodayStr());
      setCausa('');
      setObservacao('');
      setPeso('');
      setValor('');
      setDocumento('');
      setErro(null);
      setChave(novaChave());
    }
  }

  const { elegiveis, ignorados } = useMemo(() => {
    const ok = animals.filter((a) => animalPodeReceberBaixa(a.status));
    return { elegiveis: ok, ignorados: animals.length - ok.length };
  }, [animals]);

  const nascimentoMaisRecente = useMemo(
    () =>
      elegiveis.reduce<string>((max, a) => {
        const n = a.data_nascimento ? String(a.data_nascimento).slice(0, 10) : '';
        return n > max ? n : max;
      }, ''),
    [elegiveis]
  );

  const hoje = getTodayStr();
  const dataInvalida =
    !data || data > hoje || (!!nascimentoMaisRecente && data < nascimentoMaisRecente);
  const excedeLimite = elegiveis.length > MAX_BAIXA_POR_OPERACAO;
  const tipoInfo = TIPOS_BAIXA.find((t) => t.id === tipo)!;
  // Morte exige a causa (o servidor também recusa): sem ela não há análise de mortalidade.
  const causaFaltando = tipo === 'MORTE' && causa.trim().length < 3;
  // Peso, valor e documento são por animal: só aparecem na baixa de um animal (o servidor recusa em lote)
  const individual = elegiveis.length === 1;
  const pesoNum = numeroBr(peso);
  const valorNum = numeroBr(valor);
  // Indenização (morte/extravio) exige o laudo ou B.O.; o servidor também recusa sem ele.
  const laudoFaltando =
    (tipo === 'MORTE' || tipo === 'ROUBO_EXTRAVIO') &&
    individual &&
    valorNum > 0 &&
    documento.trim().length < 3;
  // Texto que não é número não pode virar baixa sem peso ou sem indenização.
  const numeroIlegivel =
    individual &&
    ((peso.trim() !== '' && !(pesoNum > 0)) || (valor.trim() !== '' && !(valorNum >= 0)));
  const pesoFaltando = tipo === 'ABATE_INTERNO' && individual && !(pesoNum > 0);
  const loteSemPeso = tipo === 'ABATE_INTERNO' && elegiveis.length > 1;
  const bloqueado =
    elegiveis.length === 0 ||
    dataInvalida ||
    excedeLimite ||
    causaFaltando ||
    laudoFaltando ||
    pesoFaltando ||
    numeroIlegivel ||
    loteSemPeso;

  const handleSubmit = async (e?: React.FormEvent) => {
    e?.preventDefault();
    if (bloqueado || salvando) {
      return;
    }
    setSalvando(true);
    setErro(null);
    try {
      const payload: BaixaPayload = {
        chave,
        tenantId: activeTenantId,
        animalIds: elegiveis.map((a) => a.id),
        tipo,
        data,
        motivo: observacao.trim() || null,
        causa: causa.trim() || null,
        pesoKg: individual && pesoNum > 0 ? pesoNum : null,
        valor: individual && valorNum >= 0 && valor.trim() !== '' ? valorNum : null,
        documento: individual ? documento.trim() || null : null,
      };
      // Com sinal grava na hora; sem sinal fica guardada no aparelho e sobe sozinha (mesma chave).
      const r = await enfileirarOuExecutar('baixar_animais', {
        tenantId: activeTenantId,
        chave: payload.chave,
        label: concordar(
          `Baixa (${tipoInfo.label}) · ${elegiveis.length} animal(is) · ${fmtBR(data)}`
        ),
        payload,
      });
      if (r === 'queued') {
        toast(
          'Sem sinal: a baixa ficou guardada neste aparelho e será enviada quando houver conexão.',
          {
            icon: '📴',
          }
        );
        onClose();
        return;
      }
      onSuccess(elegiveis.length);
    } catch (err: any) {
      setErro(err?.message || 'Não foi possível registrar a baixa.');
    } finally {
      setSalvando(false);
    }
  };

  const brincos = elegiveis
    .slice(0, 8)
    .map((a) => `#${a.brinco ?? '—'}`)
    .join(', ');

  return (
    <SidePanel
      size="medium"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={onClose}
      onSubmit={handleSubmit}
      title="Registrar baixa"
      subtitle={concordar(`${elegiveis.length} animal(is) · ${tipoInfo.label}`)}
      icon={icone}
      iconSubmit={icone}
      submitLabel="Confirmar baixa"
      loading={salvando}
      submitDisabled={bloqueado}
      submitDisabledHint={
        laudoFaltando
          ? 'Indenização exige o nº do laudo ou B.O.'
          : 'Preencha tipo, data e causa para confirmar'
      }
    >
      <div style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}>
        <div className="tauze-field-group">
          <label className="tauze-label">Tipo de baixa *</label>
          <div className="tauze-tab-group" style={{ flexWrap: 'wrap' }}>
            {TIPOS_BAIXA.map((t) => (
              <button
                key={t.id}
                type="button"
                className={`tauze-tab-item ${tipo === t.id ? 'active' : ''}`}
                onClick={() => setTipo(t.id)}
              >
                {t.label}
              </button>
            ))}
          </div>
          <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))', marginTop: '6px' }}>
            O animal passa a {tipoInfo.status} e sai do lote e do pasto. O histórico do animal é
            mantido.
          </span>
        </div>

        <div className="tauze-field-group">
          <label className="tauze-label">
            <Calendar size={14} /> Data da baixa *
          </label>
          <input
            type="date"
            className="tauze-input"
            value={data}
            min={nascimentoMaisRecente || undefined}
            max={hoje}
            onChange={(e) => setData(e.target.value)}
          />
          {dataInvalida && (
            <span
              style={{ color: '#ef4444', fontSize: '12px', marginTop: '4px', display: 'block' }}
            >
              {!data
                ? 'Informe a data da baixa.'
                : data > hoje
                  ? 'A data da baixa não pode ser futura.'
                  : `A data não pode ser anterior ao nascimento de um dos animais (${fmtBR(nascimentoMaisRecente)}).`}
            </span>
          )}
        </div>

        <div className="tauze-field-group">
          <label className="tauze-label">Causa{tipo === 'MORTE' ? ' *' : ''}</label>
          <input
            className="tauze-input"
            list="causas-baixa-animal"
            maxLength={120}
            placeholder={tipo === 'MORTE' ? 'Ex: Picada de cobra' : 'Opcional'}
            value={causa}
            onChange={(e) => setCausa(e.target.value)}
          />
          {tipo === 'MORTE' && (
            <datalist id="causas-baixa-animal">
              {CAUSAS_MORTE.map((c) => (
                <option key={c} value={c} />
              ))}
            </datalist>
          )}
        </div>

        {individual && tipo !== 'DOACAO' && (
          <div className="tauze-input-grid grid-col-3">
            <div className="tauze-field-group">
              <label className="tauze-label">Peso (kg){tipo === 'ABATE_INTERNO' ? ' *' : ''}</label>
              <input
                className="tauze-input"
                inputMode="decimal"
                placeholder={tipo === 'ABATE_INTERNO' ? 'Obrigatório' : 'Opcional'}
                value={peso}
                onChange={(e) => setPeso(e.target.value)}
              />
            </div>
            {(tipo === 'ABATE_INTERNO' || tipo === 'MORTE' || tipo === 'ROUBO_EXTRAVIO') && (
              <div className="tauze-field-group">
                <label className="tauze-label">
                  {tipo === 'ABATE_INTERNO' ? 'Valor (R$)' : 'Indenização (R$)'}
                </label>
                <input
                  className="tauze-input"
                  inputMode="decimal"
                  placeholder="Opcional"
                  value={valor}
                  onChange={(e) => setValor(e.target.value)}
                />
              </div>
            )}
            <div className="tauze-field-group">
              <label className="tauze-label">Nº do laudo / B.O.{laudoFaltando ? ' *' : ''}</label>
              <input
                className="tauze-input"
                maxLength={60}
                placeholder="Opcional"
                value={documento}
                onChange={(e) => setDocumento(e.target.value)}
              />
            </div>
          </div>
        )}
        {numeroIlegivel && (
          <div role="alert" style={{ color: '#ef4444', fontSize: '12px' }}>
            Confira o peso e o valor: use só números, como 1.250,50.
          </div>
        )}
        {loteSemPeso && (
          <div style={{ color: '#ef4444', fontSize: '12px' }}>
            O abate interno exige o peso de cada animal: registre um animal por vez.
          </div>
        )}

        <div className="tauze-field-group">
          <label className="tauze-label">Observação</label>
          <textarea
            className="tauze-input"
            rows={3}
            maxLength={500}
            placeholder="Detalhes que ajudem a auditoria (opcional)"
            value={observacao}
            onChange={(e) => setObservacao(e.target.value)}
          />
        </div>

        <div
          style={{
            padding: '12px 14px',
            borderRadius: '10px',
            background: 'hsl(var(--bg-main))',
            border: '1px solid hsl(var(--border))',
            fontSize: '12px',
            lineHeight: 1.6,
          }}
        >
          <b>{concordar(`${elegiveis.length} animal(is)`)}</b>{' '}
          {elegiveis.length === 1 ? 'receberá' : 'receberão'} a baixa
          {brincos ? `: ${brincos}${elegiveis.length > 8 ? '…' : ''}` : '.'}
          {ignorados > 0 && (
            <div
              style={{
                color: '#b45309',
                marginTop: '6px',
                display: 'flex',
                gap: '6px',
                alignItems: 'flex-start',
              }}
            >
              <AlertTriangle size={14} style={{ flexShrink: 0, marginTop: '2px' }} />
              {concordar(
                `${ignorados} animal(is) selecionado(s) já saíram do rebanho (vendido, abatido, baixado ou em embarque) e foram desconsiderados.`
              )}
            </div>
          )}
          {excedeLimite && (
            <div style={{ color: '#ef4444', marginTop: '6px' }}>
              Máximo de {MAX_BAIXA_POR_OPERACAO.toLocaleString('pt-BR')} animais por operação:
              reduza a seleção.
            </div>
          )}
          {elegiveis.length === 0 && (
            <div style={{ color: '#ef4444', marginTop: '6px' }}>
              Nenhum animal da seleção pode receber baixa.
            </div>
          )}
        </div>

        <div style={{ fontSize: '12px', color: 'hsl(var(--text-muted))', lineHeight: 1.5 }}>
          Se lançar errado, a baixa manual pode ser desfeita no dossiê do animal (Desfazer baixa).
          Descarte não é baixa: use "Marcar para descarte" na lista; o animal segue no rebanho até
          ser vendido ou abatido.
        </div>

        {erro && (
          <div
            role="alert"
            style={{
              padding: '10px 12px',
              borderRadius: '10px',
              background: 'hsl(0 84% 60% / 0.1)',
              border: '1px solid hsl(0 84% 60% / 0.3)',
              color: '#ef4444',
              fontSize: '12px',
              fontWeight: 600,
            }}
          >
            {erro}
          </div>
        )}
      </div>
    </SidePanel>
  );
};
