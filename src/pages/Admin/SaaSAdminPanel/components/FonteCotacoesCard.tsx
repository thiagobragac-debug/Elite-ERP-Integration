import React, { useState } from 'react';
import { confirmar } from '../../../../lib/dialogos';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../../../lib/supabase';
import { dataBR, hojeISO, indicadorPorId } from '../../../../lib/marketIndicators';
import '../../../Market/components/RelacaoTrocaPanel.css';

interface Execucao {
  executed_at: string;
  status: string;
  ok: number | null;
  falhas: number | null;
  atrasados: number | null;
  erro: string | null;
}
interface Saude {
  coleta_ativa: boolean;
  rotulo: string;
  licenca_numero: string | null;
  licenca_validade: string | null;
  dia_cobrado: string;
  faltando: string[];
  falhas_seguidas: number;
  avisar: boolean;
  ultimas: Execucao[];
  ultimo_aviso: {
    dia: string;
    enviado: boolean;
    destinatarios: number;
    erro: string | null;
  } | null;
}

const SITUACAO: Record<string, string> = {
  success: 'Em dia',
  skipped_all: 'Já estava em dia',
  partial: 'Veio só parte',
  stale: 'Veio a do dia anterior',
  error: 'Falhou',
};

/** Fonte das cotações do Mercado: liga/desliga, licença, últimas coletas e dias sem mercado (MER-01 e MER-05). */
export const FonteCotacoesCard: React.FC = () => {
  const qc = useQueryClient();
  const { data: s, isError } = useQuery({
    queryKey: ['market', 'saude_coleta'],
    staleTime: 60 * 1000,
    retry: 1,
    queryFn: async (): Promise<Saude> => {
      const { data, error } = await supabase.rpc('mercado_saude_coleta');
      if (error) {
        throw error;
      }
      return data as Saude;
    },
  });
  const [numeroEd, setNumeroEd] = useState<string | null>(null);
  const [validadeEd, setValidadeEd] = useState<string | null>(null);
  const [feriado, setFeriado] = useState({ data: '', nome: '' });

  const salvar = useMutation({
    mutationFn: async (ativa: boolean) => {
      const { error } = await supabase.rpc('mercado_fonte_salvar', {
        p_coleta_ativa: ativa,
        p_licenca_numero: (numeroEd ?? s?.licenca_numero) || null,
        p_licenca_validade: (validadeEd ?? s?.licenca_validade) || null,
      });
      if (error) {
        throw new Error(error.message);
      }
    },
    onSuccess: () => {
      toast.success('Fonte das cotações atualizada.');
      setNumeroEd(null);
      setValidadeEd(null);
      qc.invalidateQueries({ queryKey: ['market'] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const incluirFeriado = useMutation({
    mutationFn: async () => {
      const { error } = await supabase
        .from('market_feriados')
        .upsert({ data: feriado.data, nome: feriado.nome.trim() });
      if (error) {
        throw new Error(error.message);
      }
    },
    onSuccess: () => {
      toast.success('Dia sem mercado incluído.');
      setFeriado({ data: '', nome: '' });
      qc.invalidateQueries({ queryKey: ['market'] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  if (isError || !s) {
    return null;
  }
  const licencaVencida = !!s.licenca_validade && s.licenca_validade < hojeISO();

  return (
    <div className="glassmorphism-card" style={{ padding: 20, marginBottom: 24 }}>
      <h3 className="section-title-premium">Cotações do Mercado</h3>
      <p className="section-subtitle-premium">
        Fonte: {s.rotulo} · coleta automática {s.coleta_ativa ? 'ligada' : 'desligada'}
        {s.licenca_numero
          ? ` · licença ${s.licenca_numero}${s.licenca_validade ? ` até ${dataBR(s.licenca_validade)}` : ''}${licencaVencida ? ' (vencida)' : ''}`
          : ' · sem licença registrada'}
      </p>

      {s.avisar && (
        <p role="alert" style={{ color: '#dc2626', fontWeight: 600, fontSize: '0.88rem' }}>
          {s.faltando.length > 0
            ? `Falta a cotação de ${dataBR(s.dia_cobrado)}: ${s.faltando.map((i) => indicadorPorId(i)?.nome ?? i).join(', ')}.`
            : `${s.falhas_seguidas} coletas seguidas sem trazer a cotação do dia.`}
        </p>
      )}

      {s.ultimo_aviso && (
        <p className="rtp-fonte" style={{ margin: '8px 0' }}>
          Último aviso por e-mail (falha de {dataBR(s.ultimo_aviso.dia)}):{' '}
          {s.ultimo_aviso.enviado
            ? `enviado para ${s.ultimo_aviso.destinatarios} ${s.ultimo_aviso.destinatarios === 1 ? 'administrador' : 'administradores'}.`
            : `não enviado, ${s.ultimo_aviso.erro ?? 'motivo não registrado'}.`}
        </p>
      )}

      {s.ultimas.length > 0 && (
        <div style={{ overflowX: 'auto', margin: '12px 0' }}>
          <table className="tabela-quadro mkt-tabela">
            <thead>
              <tr>
                <th>Coleta</th>
                <th>Resultado</th>
                <th>Em dia</th>
                <th>Do dia anterior</th>
                <th>Sem resposta</th>
              </tr>
            </thead>
            <tbody>
              {s.ultimas.map((u) => (
                <tr key={u.executed_at} title={u.erro ?? undefined}>
                  <td>
                    {new Date(u.executed_at).toLocaleString('pt-BR', {
                      day: '2-digit',
                      month: '2-digit',
                      hour: '2-digit',
                      minute: '2-digit',
                    })}
                  </td>
                  <td>{SITUACAO[u.status] ?? u.status}</td>
                  <td>{u.ok ?? 0}</td>
                  <td>{u.atrasados ?? 0}</td>
                  <td>{u.falhas ?? 0}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      <div className="mkt-campos">
        <label>
          Número da licença
          <input
            value={numeroEd ?? s.licenca_numero ?? ''}
            maxLength={80}
            onChange={(e) => setNumeroEd(e.target.value)}
          />
        </label>
        <label>
          Validade
          <input
            type="date"
            value={validadeEd ?? s.licenca_validade ?? ''}
            onChange={(e) => setValidadeEd(e.target.value)}
          />
        </label>
        <button
          type="button"
          className="glass-btn primary"
          disabled={salvar.isPending || (numeroEd === null && validadeEd === null)}
          onClick={() => salvar.mutate(s.coleta_ativa)}
        >
          Salvar licença
        </button>
        <button
          type="button"
          className="glass-btn secondary"
          disabled={salvar.isPending}
          onClick={async () => {
            if (
              !s.coleta_ativa ||
              (await confirmar(
                'Desligar a coleta? As cotações do CEPEA somem para todos os clientes e cada um passa a ver só os preços que lançar.'
              ))
            ) {
              salvar.mutate(!s.coleta_ativa);
            }
          }}
        >
          {s.coleta_ativa ? 'Desligar coleta' : 'Ligar coleta'}
        </button>
      </div>

      <form
        style={{ marginTop: 16 }}
        onSubmit={(e) => {
          e.preventDefault();
          incluirFeriado.mutate();
        }}
      >
        <div className="mkt-campos">
          <label>
            Dia sem mercado
            <input
              type="date"
              required
              value={feriado.data}
              onChange={(e) => setFeriado({ ...feriado, data: e.target.value })}
            />
          </label>
          <label>
            Motivo
            <input
              required
              maxLength={80}
              value={feriado.nome}
              onChange={(e) => setFeriado({ ...feriado, nome: e.target.value })}
            />
          </label>
          <button
            type="submit"
            className="glass-btn secondary"
            disabled={incluirFeriado.isPending || !feriado.nome.trim()}
          >
            Incluir
          </button>
        </div>
        <div className="rtp-fonte">
          Os feriados nacionais e os dias sem pregão até 2035 já estão cadastrados. Nesses dias a
          cotação não é cobrada.
        </div>
      </form>
    </div>
  );
};
