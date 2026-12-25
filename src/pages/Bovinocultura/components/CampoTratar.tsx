import { concordar } from '../../../lib/concordar';
import React, { useEffect, useRef, useState } from 'react';
import toast from 'react-hot-toast';
import { salvarManejoSanitario } from '../../../lib/offlineJobHandlers';
import { chaveListaCampo, listaComCache } from '../../../lib/listaComCache';
import { buscarProdutosDoCarrinho } from '../../../lib/carrinhoCampo';
import {
  SANITARIO_VAZIO,
  comUuidEstavel,
  erroSanitario,
  montarItensSanitarios,
} from '../../../utils/curral';
import { hojeBrasilia } from '../../../utils/date';
import { resumoDaDose } from '../../../utils/dose';

interface Props {
  tenantId: string;
  fazendaPadrao: string;
  animais: { id: string; fazenda_id?: string | null; peso_atual?: number | null }[];
  onFeito: () => void;
}

const campo: React.CSSProperties = { fontSize: 16, minHeight: 48, width: '100%' };

/** Vacinar/tratar os animais escolhidos; sem sinal fica na fila como o manejo de sempre. */
export const CampoTratar: React.FC<Props> = ({ tenantId, fazendaPadrao, animais, onFeito }) => {
  const [s, setS] = useState({ ...SANITARIO_VAZIO, ativo: true });
  const [produtos, setProdutos] = useState<any[]>([]);
  const [salvando, setSalvando] = useState(false);
  const uuidsRef = useRef(new Map<string, string>());

  useEffect(() => {
    void listaComCache<any>(
      chaveListaCampo('carrinho_produtos', tenantId, 'bovinocultura_sanidade', 'consumption'),
      () => buscarProdutosDoCarrinho(tenantId, 'bovinocultura_sanidade', 'consumption')
    ).then((r) => setProdutos(r.data ?? []));
  }, [tenantId]);

  const unidade = produtos.find((p) => p.id === s.produto_id)?.unidade as string | undefined;
  const resumo = s.produto_id
    ? resumoDaDose(
        s.dose,
        animais.map((a) => a.peso_atual),
        unidade
      )
    : null;

  const salvar = async () => {
    const data = hojeBrasilia();
    const erro = erroSanitario(s, data, unidade);
    if (erro) {
      toast.error(erro);
      return;
    }
    const grupos = montarItensSanitarios(s, animais, data, fazendaPadrao);
    if (grupos.some((g) => !g.fazendaId)) {
      toast.error('Escolha uma fazenda no menu antes de registrar.');
      return;
    }
    setSalvando(true);
    try {
      let naFila = false;
      for (const g of grupos) {
        // eslint-disable-next-line no-await-in-loop
        const r = await salvarManejoSanitario(
          comUuidEstavel(
            g.itens.map((i) => ({ ...i, observacao: 'Modo Campo' })),
            g.fazendaId,
            uuidsRef.current
          ),
          { tenantId, fazendaId: g.fazendaId }
        );
        naFila = naFila || r === 'queued';
      }
      uuidsRef.current.clear();
      toast.success(
        naFila ? 'Guardado neste aparelho: será enviado quando houver sinal.' : 'Manejo registrado.'
      );
      onFeito();
    } catch (e: any) {
      toast.error(e?.message ?? 'Não foi possível registrar.');
    } finally {
      setSalvando(false);
    }
  };

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
      <select
        className="tauze-input"
        style={campo}
        aria-label="Tipo de manejo"
        value={s.tipo}
        onChange={(e) => setS((p) => ({ ...p, tipo: e.target.value }))}
      >
        <option value="vacina">Vacina</option>
        <option value="vermifugo">Vermífugo</option>
        <option value="tratamento">Tratamento</option>
      </select>
      <select
        className="tauze-input"
        style={campo}
        aria-label="Produto do estoque"
        value={s.produto_id}
        onChange={(e) => {
          const prod = produtos.find((x) => x.id === e.target.value);
          setS((p) => ({
            ...p,
            produto_id: e.target.value,
            produto: prod?.nome ?? '',
            titulo: p.titulo || (prod?.nome ?? ''),
            carencia_dias: String(prod?.carencia_abate_dias ?? 0),
          }));
        }}
      >
        <option value="">Produto do estoque</option>
        {produtos.map((p) => (
          <option key={p.id} value={p.id}>
            {p.nome}
          </option>
        ))}
      </select>
      {(
        [
          ['titulo', 'Descrição (ex.: Aftosa)', 'text'],
          ['dose', 'Dose (ex.: 5 ml ou 1 ml/50 kg)', 'text'],
          ['carencia_dias', 'Carência de abate (dias)', 'number'],
          ['lote_produto', 'Lote do frasco (opcional)', 'text'],
          ['validade_produto', 'Validade do frasco (opcional)', 'date'],
        ] as const
      ).map(([k, rotulo, tipo]) => (
        <label key={k} className="tauze-label">
          {rotulo}
          <input
            className="tauze-input"
            style={campo}
            type={tipo}
            value={s[k]}
            onChange={(e) => setS((p) => ({ ...p, [k]: e.target.value }))}
          />
        </label>
      ))}
      {resumo && (
        <div role="status" style={{ fontSize: 15, fontWeight: 700 }}>
          {resumo}
        </div>
      )}
      <button
        type="button"
        className="primary-btn"
        style={{ minHeight: 52 }}
        disabled={salvando || animais.length === 0}
        onClick={() => void salvar()}
      >
        {salvando ? 'Salvando…' : concordar(`Registrar em ${animais.length} animal(is)`)}
      </button>
    </div>
  );
};
