/**
 * VEN-13 (devolução de venda) e VEN-12 (anotar o documento fiscal emitido fora do sistema).
 * Só chamam as funções do servidor; o sistema não emite nota na SEFAZ nem gera nota de devolução (alinhar com o contador).
 */
import React, { useEffect, useState } from 'react';
import { useEnvioUnico } from '../../../hooks/useEnvioUnico';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { traduzErroVendas } from '../../../lib/vendasErros';
import { formatCurrency, quantia } from '../../../utils/format';
import {
  chaveAcessoValida,
  formatarChave,
  serieENumeroDaChave,
  somenteDigitos,
} from '../../../lib/chaveAcesso';
import { CampoNumero } from '../../../components/Form/CampoNumero';

const caixa: React.CSSProperties = {
  background: 'hsl(var(--bg-card, 0 0% 100%))',
  borderRadius: 12,
  padding: 24,
  width: 560,
  maxWidth: '94vw',
  maxHeight: '90vh',
  overflow: 'auto',
};
const fundo: React.CSSProperties = {
  position: 'fixed',
  inset: 0,
  background: 'rgba(15,23,42,0.5)',
  zIndex: 1000,
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
};

interface ItemNota {
  id: string;
  descricao: string | null;
  quantidade: number;
  unidade: string | null;
  total: number;
  devolvido: number;
}

export const DevolucaoVendaModal: React.FC<{
  nota: any | null;
  onClose: () => void;
  onDone: () => void;
}> = ({ nota, onClose, onDone }) => {
  const [itens, setItens] = useState<ItemNota[]>([]);
  const [qtd, setQtd] = useState<Record<string, string>>({});
  const [motivo, setMotivo] = useState('');
  const { enviar, ocupado, idDoEnvio, concluirEnvio } = useEnvioUnico();
  const salvando = ocupado('devolucao');
  // outra nota é outra devolução: não reaproveita a chave da tentativa anterior
  const notaId = nota?.id;
  useEffect(() => () => concluirEnvio('devolucao'), [notaId, concluirEnvio]);

  useEffect(() => {
    if (!nota) {
      return;
    }
    let cancelado = false;
    (async () => {
      const [it, dv] = await Promise.all([
        supabase
          .from('notas_saida_itens')
          .select('id, descricao, quantidade, unidade, total')
          .eq('nota_id', nota.id)
          .order('created_at'),
        supabase
          .from('notas_saida_devolucoes')
          .select('item_id, quantidade')
          .eq('nota_id', nota.id),
      ]);
      if (cancelado) {
        return;
      }
      const jaDevolvido: Record<string, number> = {};
      (dv.data || []).forEach((d: any) => {
        jaDevolvido[d.item_id] = (jaDevolvido[d.item_id] || 0) + Number(d.quantidade);
      });
      setItens(
        (it.data || []).map((i: any) => ({
          id: i.id,
          descricao: i.descricao,
          quantidade: Number(i.quantidade),
          unidade: i.unidade,
          total: Number(i.total),
          devolvido: jaDevolvido[i.id] || 0,
        }))
      );
      setQtd({});
      setMotivo('');
    })();
    return () => {
      cancelado = true;
    };
  }, [nota]);

  if (!nota) {
    return null;
  }
  const linhas = itens
    .map((i) => ({ i, q: parseFloat(qtd[i.id] || '') || 0 }))
    .filter((x) => x.q > 0);
  const valorTotal = linhas.reduce((a, x) => a + (x.q * x.i.total) / (x.i.quantidade || 1), 0);

  const confirmar = async () => {
    if (linhas.length === 0) {
      toast.error('Informe a quantidade devolvida de pelo menos um item.');
      return;
    }
    if (motivo.trim().length < 5) {
      toast.error('Informe o motivo da devolução (mínimo 5 caracteres).');
      return;
    }
    const { data, error } = await supabase.rpc('registrar_devolucao_venda', {
      p_nota: nota.id,
      p_itens: linhas.map((x) => ({ item_id: x.i.id, quantidade: x.q })),
      p_motivo: motivo.trim(),
      p_chave: idDoEnvio('devolucao'),
    });
    if (error) {
      toast.error(`Não foi possível registrar: ${traduzErroVendas(error)}`);
      return;
    }
    const r = data as any;
    concluirEnvio('devolucao');
    if (r.repetida) {
      toast.success('Esta devolução já estava registrada.');
      onDone();
      onClose();
      return;
    }
    toast.success(
      `Devolução registrada: ${formatCurrency(Number(r.valor_devolvido))} — abatido em títulos ${formatCurrency(Number(r.abatido_em_titulos))}${
        Number(r.credito_do_cliente) > 0
          ? `; crédito do cliente ${formatCurrency(Number(r.credito_do_cliente))}`
          : ''
      }.`,
      { duration: 8000 }
    );
    onDone();
    onClose();
  };

  return (
    <div style={fundo} onClick={onClose}>
      <div
        style={caixa}
        role="dialog"
        aria-modal="true"
        aria-labelledby="titulo-devolucao"
        onClick={(e) => e.stopPropagation()}
      >
        <h3 id="titulo-devolucao" style={{ margin: 0, fontSize: 16, fontWeight: 800 }}>
          Devolução da nota {nota.numero_nota}
        </h3>
        <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
          O que voltar entra no estoque pelo custo da saída. O valor devolvido abate os títulos em
          aberto da nota (do último vencimento para o primeiro); o que não couber vira crédito do
          cliente. Não emite nota de devolução: combine com o contador.
        </p>
        {itens.map((i) => {
          const livre = i.quantidade - i.devolvido;
          return (
            <div
              key={i.id}
              style={{
                display: 'flex',
                gap: 8,
                alignItems: 'center',
                fontSize: 13,
                padding: '4px 0',
              }}
            >
              <span style={{ flex: 1 }}>
                {i.descricao || 'Item'} — vendido {quantia(i.quantidade)} {i.unidade || ''}
                {i.devolvido > 0 ? ` (já devolvido ${i.devolvido})` : ''}
              </span>
              <CampoNumero
                casas={4}
                milharComPonto
                className="tauze-input"
                style={{ width: 90 }}
                min="0"
                max={livre}
                disabled={livre <= 0}
                placeholder={livre <= 0 ? 'tudo devolvido' : `até ${livre}`}
                value={qtd[i.id] || ''}
                onChange={(e) => setQtd({ ...qtd, [i.id]: e.target.value })}
              />
            </div>
          );
        })}
        <textarea
          rows={2}
          placeholder="Motivo da devolução (mínimo 5 caracteres)"
          value={motivo}
          onChange={(e) => setMotivo(e.target.value)}
          style={{
            width: '100%',
            marginTop: 8,
            padding: 8,
            borderRadius: 8,
            border: '1px solid hsl(var(--border))',
          }}
        />
        <div style={{ fontWeight: 700, marginTop: 8 }}>
          Valor devolvido: {formatCurrency(Math.round(valorTotal * 100) / 100)}
        </div>
        <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8, marginTop: 12 }}>
          <button className="secondary-btn" onClick={onClose}>
            Voltar
          </button>
          <button
            className="primary-btn"
            disabled={salvando}
            onClick={() => enviar('devolucao', confirmar)}
          >
            {salvando ? 'Registrando...' : 'Registrar devolução'}
          </button>
        </div>
      </div>
    </div>
  );
};

export const AnotarDocumentoModal: React.FC<{
  nota: any | null;
  onClose: () => void;
  onDone: () => void;
}> = ({ nota, onClose, onDone }) => {
  const [chave, setChave] = useState(nota?.chave_acesso || '');
  const [cfop, setCfop] = useState(nota?.cfop || '');
  const [data, setData] = useState(
    nota?.data_autorizacao ? String(nota.data_autorizacao).slice(0, 10) : ''
  );
  const [salvando, setSalvando] = useState(false);

  if (!nota) {
    return null;
  }
  const dig = somenteDigitos(chave);
  const ok = chaveAcessoValida(dig);
  const sn = ok ? serieENumeroDaChave(dig) : null;

  const salvar = async () => {
    if (!ok) {
      toast.error('A chave de acesso precisa ter 44 dígitos com dígito verificador correto.');
      return;
    }
    if (cfop && !/^\d{4}$/.test(cfop)) {
      toast.error('O CFOP deve ter 4 dígitos.');
      return;
    }
    setSalvando(true);
    const { error } = await supabase.rpc('anotar_documento_fiscal', {
      p_nota: nota.id,
      p_chave: dig,
      p_cfop: cfop || null,
      p_serie: null,
      p_data_autorizacao: data || null,
    });
    setSalvando(false);
    if (error) {
      toast.error(`Não foi possível anotar: ${traduzErroVendas(error)}`);
      return;
    }
    toast.success('Documento fiscal anotado; o número e a série foram para os títulos da nota.');
    onDone();
    onClose();
  };

  return (
    <div style={fundo} onClick={onClose}>
      <div
        style={caixa}
        role="dialog"
        aria-modal="true"
        aria-labelledby="titulo-documento"
        onClick={(e) => e.stopPropagation()}
      >
        <h3 id="titulo-documento" style={{ margin: 0, fontSize: 16, fontWeight: 800 }}>
          Documento fiscal da nota {nota.numero_nota}
        </h3>
        <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
          Anote aqui os dados do documento emitido fora do sistema. O sistema não emite nota na
          SEFAZ: isto é só o registro para o contador e o livro caixa.
        </p>
        <input
          className="tauze-input"
          style={{ width: '100%' }}
          inputMode="numeric"
          placeholder="Chave de acesso (44 dígitos)"
          value={formatarChave(chave)}
          onChange={(e) => setChave(somenteDigitos(e.target.value))}
        />
        <div
          style={{
            fontSize: 11,
            marginTop: 4,
            color: ok ? 'hsl(var(--success))' : 'hsl(var(--text-muted))',
          }}
        >
          {ok && sn
            ? `✓ Chave válida — nota ${sn.numero}, série ${sn.serie}`
            : `${dig.length}/44 dígitos${dig.length === 44 ? ' — dígito verificador não confere' : ''}`}
        </div>
        <div style={{ display: 'flex', gap: 8, marginTop: 8 }}>
          <input
            className="tauze-input"
            style={{ width: 120 }}
            inputMode="numeric"
            maxLength={4}
            placeholder="CFOP"
            value={cfop}
            onChange={(e) => setCfop(somenteDigitos(e.target.value))}
          />
          <input
            className="tauze-input"
            type="date"
            value={data}
            onChange={(e) => setData(e.target.value)}
          />
        </div>
        <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8, marginTop: 12 }}>
          <button className="secondary-btn" onClick={onClose}>
            Voltar
          </button>
          <button className="primary-btn" disabled={salvando || !ok} onClick={salvar}>
            {salvando ? 'Gravando...' : 'Anotar documento'}
          </button>
        </div>
      </div>
    </div>
  );
};
