import React, { useState } from 'react';
import { HandCoins, Undo2 } from 'lucide-react';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';
import { getTodayStr } from '../../../utils/date';
import { numeroBr } from '../../../utils/numeroDigitado';

interface IndenizacaoAnimal {
  id: string;
  brinco?: string;
  baixa_data?: string | null;
  baixa_valor?: number | string | null;
  baixa_documento?: string | null;
  baixa_indenizacao_recebida_em?: string | null;
  baixa_indenizacao_recebida_valor?: number | string | null;
}

/** Baixa por morte ou roubo/extravio com valor de indenização informado na baixa. */
export const temIndenizacaoEsperada = (a: {
  baixa_tipo?: string | null;
  baixa_valor?: number | string | null;
}): boolean =>
  (a.baixa_tipo === 'MORTE' || a.baixa_tipo === 'ROUBO_EXTRAVIO') && Number(a.baixa_valor ?? 0) > 0;

interface IndenizacaoModalProps {
  isOpen: boolean;
  onClose: () => void;
  animal: IndenizacaoAnimal | null;
  activeTenantId: string;
  onSuccess: (acao: 'registrada' | 'desfeita') => void;
}

const brl = (v: number | string | null | undefined) =>
  Number(v ?? 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/**
 * Indenização de baixa por morte ou roubo/extravio (PCT-20f, opção B): o valor informado na baixa é só o
 * ESPERADO. Vira receita quando o dinheiro é recebido e há laudo ou B.O.; a perda segue bruta no custo do lote.
 * Com recebimento já registrado o painel só permite desfazê-lo (com motivo).
 */
export const IndenizacaoModal: React.FC<IndenizacaoModalProps> = ({
  isOpen,
  onClose,
  animal,
  activeTenantId,
  onSuccess,
}) => {
  const [data, setData] = useState(getTodayStr());
  const [valor, setValor] = useState('');
  const [documento, setDocumento] = useState('');
  const [motivo, setMotivo] = useState('');
  const [salvando, setSalvando] = useState(false);
  const [erro, setErro] = useState<string | null>(null);

  const [abertoAntes, setAbertoAntes] = useState(false);
  if (abertoAntes !== isOpen) {
    setAbertoAntes(isOpen);
    if (isOpen) {
      setData(getTodayStr());
      setValor(animal?.baixa_valor ? String(animal.baixa_valor).replace('.', ',') : '');
      setDocumento('');
      setMotivo('');
      setErro(null);
    }
  }

  const recebida = !!animal?.baixa_indenizacao_recebida_em;
  const temLaudo = !!animal?.baixa_documento?.trim();
  const valorNum = numeroBr(valor);
  const hoje = getTodayStr();
  const baixaData = animal?.baixa_data ? String(animal.baixa_data).slice(0, 10) : '';

  const faltaLaudo = !recebida && !temLaudo && documento.trim().length < 3;
  const dataInvalida = !data || data > hoje || (!!baixaData && data < baixaData);
  const bloqueado = !animal
    ? true
    : recebida
      ? motivo.trim().length < 5
      : !(valorNum > 0) || dataInvalida || faltaLaudo;

  const hint = recebida
    ? 'Informe o motivo (mínimo 5 letras)'
    : !(valorNum > 0)
      ? 'Informe o valor recebido'
      : dataInvalida
        ? 'A data do recebimento não pode ser futura nem anterior à baixa'
        : 'Informe o nº do laudo ou B.O. para reconhecer a indenização';

  const handleSubmit = async (e?: React.FormEvent) => {
    e?.preventDefault();
    if (bloqueado || salvando || !animal) {
      return;
    }
    setSalvando(true);
    setErro(null);
    try {
      const { error } = recebida
        ? await supabase.rpc('rpc_desfazer_indenizacao', {
            p_tenant_id: activeTenantId,
            p_animal_id: animal.id,
            p_motivo: motivo.trim(),
          })
        : await supabase.rpc('rpc_registrar_indenizacao', {
            p_tenant_id: activeTenantId,
            p_animal_id: animal.id,
            p_data: data,
            p_valor: valorNum,
            p_documento: temLaudo ? null : documento.trim(),
          });
      if (error) {
        throw error;
      }
      onSuccess(recebida ? 'desfeita' : 'registrada');
    } catch (err: any) {
      setErro(err?.message || 'Não foi possível salvar a indenização.');
    } finally {
      setSalvando(false);
    }
  };

  return (
    <SidePanel
      size="medium"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={onClose}
      onSubmit={handleSubmit}
      title={recebida ? 'Desfazer recebimento da indenização' : 'Registrar indenização recebida'}
      subtitle={animal?.brinco ? `Animal ${animal.brinco}` : ''}
      icon={HandCoins}
      iconSubmit={recebida ? Undo2 : HandCoins}
      submitLabel={recebida ? 'Desfazer recebimento' : 'Registrar recebimento'}
      loading={salvando}
      submitDisabled={bloqueado}
      submitDisabledHint={hint}
    >
      <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
        <div style={{ fontSize: '13px', lineHeight: 1.6 }}>
          Esperado na baixa: <b>{brl(animal?.baixa_valor)}</b>
          {recebida && (
            <>
              {' '}
              · recebido <b>{brl(animal?.baixa_indenizacao_recebida_valor)}</b> em{' '}
              {String(animal?.baixa_indenizacao_recebida_em)
                .slice(0, 10)
                .split('-')
                .reverse()
                .join('/')}
            </>
          )}
          . A perda continua inteira no custo do lote; só o valor recebido, com laudo, vira receita.
        </div>
        {recebida ? (
          <div className="tauze-field-group">
            <label className="tauze-label">Motivo *</label>
            <textarea
              className="tauze-input"
              rows={3}
              maxLength={300}
              placeholder="Ex.: valor lançado no animal errado"
              value={motivo}
              onChange={(e) => setMotivo(e.target.value)}
            />
          </div>
        ) : (
          <div className="tauze-input-grid grid-col-2">
            <div className="tauze-field-group">
              <label className="tauze-label">Data do recebimento *</label>
              <input
                className="tauze-input"
                type="date"
                max={hoje}
                value={data}
                onChange={(e) => setData(e.target.value)}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Valor recebido (R$) *</label>
              <input
                className="tauze-input"
                inputMode="decimal"
                value={valor}
                onChange={(e) => setValor(e.target.value)}
              />
            </div>
            {!temLaudo && (
              <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
                <label className="tauze-label">Nº do laudo / B.O. *</label>
                <input
                  className="tauze-input"
                  maxLength={60}
                  value={documento}
                  onChange={(e) => setDocumento(e.target.value)}
                />
              </div>
            )}
          </div>
        )}
        {erro && (
          <div role="alert" style={{ color: '#ef4444', fontSize: '12px', fontWeight: 600 }}>
            {erro}
          </div>
        )}
      </div>
    </SidePanel>
  );
};
