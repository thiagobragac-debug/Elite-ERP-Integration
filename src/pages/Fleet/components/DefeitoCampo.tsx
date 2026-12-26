import React, { useState } from 'react';
import { MaisDados } from '../../../components/Campo/MaisDados';
import { nomeDoDia } from '../../../lib/campoMemoria';
import { quantia } from '../../../utils/format';
import { PeDoCampo } from '../../../components/Campo/MolduraDoCampo';
import toast from 'react-hot-toast';
import { useTenant } from '../../../contexts/TenantContext';
import { CampoNumero } from '../../../components/Form/CampoNumero';
import { getTodayStr } from '../../../utils/date';
import type { MaquinaMedidor } from '../../../utils/manutencaoFrota';
import { DiaDoServico } from './DiaDoServico';
import { novoId } from '../utils/filaOffline';
import type { DefeitoGuardado } from '../utils/filasFrota';
import { motivoDaLeitura } from '../utils/leituraMedidor';

const DEFEITOS = [
  'Não liga',
  'Vazamento',
  'Pneu',
  'Freio',
  'Elétrica',
  'Esquentando',
  'Hidráulico',
  'Barulho',
];

interface Props {
  maquinaId: string;
  maquina: (MaquinaMedidor & { nome?: string | null; fazenda_id?: string | null }) | null;
  responsavel: string;
  /** aviso guardado no aparelho e recusado, aberto para corrigir (mantém o mesmo id) */
  inicial?: DefeitoGuardado | null;
  /** guarda no aparelho e envia; lança quando o servidor recusa */
  onSalvar: (d: DefeitoGuardado) => Promise<'enviado' | 'guardado' | 'aguardando'>;
  onSalvo: () => void;
}

/** FRO-16: o operador avisa o defeito do campo e a OS corretiva nasce para o gestor tratar. */
export const DefeitoCampo: React.FC<Props> = ({
  maquinaId,
  maquina,
  responsavel,
  inicial,
  onSalvar,
  onSalvo,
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

  const partes = descricao
    .split(',')
    .map((x) => x.trim())
    .filter(Boolean);
  const temDefeito = (d: string) => partes.includes(d);
  /** Tocar põe ou tira o defeito do texto; o que a pessoa escreveu continua. */
  const alternar = (d: string) =>
    setDescricao((temDefeito(d) ? partes.filter((x) => x !== d) : [...partes, d]).join(', '));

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
    if (Number(leitura) < 0) {
      toast.error('A leitura não pode ser negativa.');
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
      <div className="campo-opcoes" role="group" aria-label="Defeitos comuns">
        {DEFEITOS.map((d) => (
          <button key={d} type="button" aria-pressed={temDefeito(d)} onClick={() => alternar(d)}>
            {d}
          </button>
        ))}
      </div>
      <label style={{ display: 'block', margin: '12px 0' }}>
        <span className="tauze-label">O que aconteceu</span>
        <textarea
          className="tauze-input tauze-textarea"
          rows={2}
          placeholder="Toque acima ou escreva"
          style={{ fontSize: 18 }}
          value={descricao}
          onChange={(e) => setDescricao(e.target.value)}
        />
      </label>
      <label className="campo-marcar">
        <input type="checkbox" checked={parada} onChange={(e) => setParada(e.target.checked)} />A
        máquina está parada
      </label>
      <MaisDados
        resumo={[
          nomeDoDia(dia),
          leitura ? `medidor em ${quantia(Number(leitura), 1)}` : 'sem leitura do medidor',
        ].join(', ')}
      >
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
      </MaisDados>
      <PeDoCampo>
        <button className="primary-btn" onClick={enviar} disabled={enviando}>
          {enviando ? 'Salvando...' : 'Avisar defeito'}
        </button>
      </PeDoCampo>
    </div>
  );
};
