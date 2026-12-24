import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { useTenant } from '../../../contexts/TenantContext';
import { CampoNumero } from '../../../components/Form/CampoNumero';
import { getTodayStr } from '../../../utils/date';
import type { MaquinaMedidor } from '../../../utils/manutencaoFrota';
import { DiaDoServico } from './DiaDoServico';
import { novoId } from '../utils/filaOffline';
import type { DefeitoGuardado } from '../utils/filasFrota';
import { motivoDaLeitura } from '../utils/leituraMedidor';

interface Props {
  maquinaId: string;
  maquina: (MaquinaMedidor & { nome?: string | null; fazenda_id?: string | null }) | null;
  responsavel: string;
  /** aviso guardado no aparelho e recusado, aberto para corrigir (mantém o mesmo id) */
  inicial?: DefeitoGuardado | null;
  /** guarda no aparelho e envia; lança quando o servidor recusa */
  onSalvar: (d: DefeitoGuardado) => Promise<'enviado' | 'guardado' | 'aguardando'>;
  onSalvo: () => void;
  onVoltar: () => void;
}

/** FRO-16: o operador avisa o defeito do campo e a OS corretiva nasce para o gestor tratar. */
export const DefeitoCampo: React.FC<Props> = ({
  maquinaId,
  maquina,
  responsavel,
  inicial,
  onSalvar,
  onSalvo,
  onVoltar,
}) => {
  const { activeTenantId } = useTenant();
  const p = inicial?.payload;
  const [descricao, setDescricao] = useState<string>(p?.descricao || '');
  const [dia, setDia] = useState<string>(p?.data_inicio || getTodayStr());
  const [leitura, setLeitura] = useState(p?.valor_medidor != null ? String(p.valor_medidor) : '');
  const [parada, setParada] = useState(p?.status === 'in_progress');
  const [enviando, setEnviando] = useState(false);
  // trocou de máquina: a leitura digitada era da outra; a descrição continua
  const [maquinaDaLeitura, setMaquinaDaLeitura] = useState(maquinaId);
  if (maquinaId !== maquinaDaLeitura) {
    setMaquinaDaLeitura(maquinaId);
    if (maquinaDaLeitura) {
      setLeitura('');
    }
  }

  const enviar = async () => {
    if (!maquinaId) {
      toast.error('Escolha a máquina.');
      return;
    }
    if (!maquina) {
      toast.error('Não achei a ficha desta máquina neste aparelho. Escolha a máquina na lista.');
      return;
    }
    if (!dia || dia > getTodayStr()) {
      toast.error('Confira o dia: a data não pode ficar vazia nem ser futura.');
      return;
    }
    if (!descricao.trim()) {
      toast.error('Descreva o defeito.');
      return;
    }
    setEnviando(true);
    try {
      const valor = leitura === '' ? null : Number(leitura);
      const leituraMotivo = await motivoDaLeitura({
        maquinaId,
        data: dia,
        leitura: valor,
        maquina,
      });
      const r = await onSalvar({
        id: inicial?.id ?? novoId(),
        maquina_nome: maquina.nome || 'Máquina',
        payload: {
          tenant_id: activeTenantId,
          fazenda_id: maquina.fazenda_id ?? null,
          maquina_id: maquinaId,
          tipo: 'corretiva',
          tipo_manutencao: 'corretiva',
          descricao: descricao.trim(),
          data_inicio: dia,
          // parada: a máquina passa a constar como em manutenção
          status: parada ? 'in_progress' : 'open',
          responsavel: responsavel.trim() || null,
          valor_medidor: valor,
          ...(leituraMotivo ? { leitura_motivo: leituraMotivo } : {}),
        },
      });
      if (r === 'enviado') {
        toast.success('Defeito avisado. A ordem de serviço foi aberta.');
      } else if (r === 'guardado') {
        toast.success(
          'Sem sinal: aviso guardado no aparelho. Ele sobe sozinho quando o sinal voltar; se for urgente, avise também por rádio ou pessoalmente.',
          { duration: 8000 }
        );
      }
      onSalvo();
    } catch (err: any) {
      toast.error(`Não foi possível avisar: ${err?.message || 'sem conexão'}`);
    } finally {
      setEnviando(false);
    }
  };

  return (
    <div>
      <label style={{ display: 'block', marginBottom: 12 }}>
        <span className="tauze-label">O que aconteceu</span>
        <textarea
          className="tauze-input tauze-textarea"
          rows={4}
          style={{ fontSize: 18 }}
          value={descricao}
          onChange={(e) => setDescricao(e.target.value)}
        />
      </label>
      <DiaDoServico valor={dia} onChange={setDia} />
      <label style={{ display: 'block', marginBottom: 12 }}>
        <span className="tauze-label">Leitura do horímetro ou odômetro (opcional)</span>
        <CampoNumero
          casas={1}
          className="tauze-input"
          min="0"
          style={{ minHeight: 52, fontSize: 18 }}
          value={leitura}
          onChange={(e) => setLeitura(e.target.value)}
        />
      </label>
      <label style={{ display: 'flex', gap: 10, alignItems: 'center', marginBottom: 16 }}>
        <input type="checkbox" checked={parada} onChange={(e) => setParada(e.target.checked)} />
        <span>A máquina está parada</span>
      </label>
      <button
        className="primary-btn"
        style={{ width: '100%', minHeight: 56, fontSize: 18 }}
        onClick={enviar}
        disabled={enviando}
      >
        {enviando ? 'Salvando...' : 'Avisar defeito'}
      </button>
      <button
        className="glass-btn secondary"
        style={{ width: '100%', minHeight: 48, marginTop: 8 }}
        onClick={onVoltar}
      >
        Voltar
      </button>
    </div>
  );
};
