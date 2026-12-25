import React from 'react';
import { DadosDaFicha } from '../../../components/Campo/DadosDaFicha';
import { concordar } from '../../../lib/concordar';
import { quantia } from '../../../utils/format';

interface Animal {
  id: string;
  brinco?: string;
  sexo?: string | null;
  categoria?: string | null;
  data_nascimento?: string | null;
  lote_id?: string | null;
  peso_atual?: number | null;
}

const MAX_BRINCOS = 40;
const MAX_LOTES = 5;
const dataBR = (iso: string) => iso.slice(0, 10).split('-').reverse().join('/');

/** Tela larga: quem foi escolhido fica à vista enquanto se preenche. No celular o alto da tela já diz. */
export const FichaDosEscolhidos: React.FC<{
  animais: Animal[];
  lotes: { id: string; nome: string }[];
}> = ({ animais, lotes }) => {
  const nomeDoLote = (id?: string | null) => lotes.find((l) => l.id === id)?.nome ?? 'Sem lote';
  if (animais.length === 1) {
    const [a] = animais;
    const sexo = a.sexo === 'M' ? 'macho' : a.sexo === 'F' ? 'fêmea' : '';
    return (
      <div className="campo-ficha campo-so-largo">
        <h2 className="campo-quem">Brinco {a.brinco ?? '—'}</h2>
        <DadosDaFicha
          dados={[
            !!(a.categoria || sexo) && {
              nome: 'Categoria',
              valor: [a.categoria, sexo].filter(Boolean).join(', '),
            },
            { nome: 'Lote', valor: nomeDoLote(a.lote_id) },
            !!a.peso_atual && { nome: 'Último peso', valor: `${quantia(a.peso_atual)} kg` },
            !!a.data_nascimento && { nome: 'Nascimento', valor: dataBR(a.data_nascimento) },
          ]}
        />
      </div>
    );
  }
  const porLote = new Map<string, number>();
  animais.forEach((a) => {
    const nome = nomeDoLote(a.lote_id);
    porLote.set(nome, (porLote.get(nome) ?? 0) + 1);
  });
  const sobram = animais.length - MAX_BRINCOS;
  return (
    <div className="campo-ficha campo-so-largo">
      <h2 className="campo-quem">{concordar(`${animais.length} animal(is)`)}</h2>
      <p className="campo-aviso">
        {animais
          .slice(0, MAX_BRINCOS)
          .map((a) => a.brinco ?? '—')
          .join(', ')}
        {sobram > 0 && ` e mais ${sobram.toLocaleString('pt-BR')}`}
      </p>
      <DadosDaFicha
        dados={[...porLote]
          .sort((a, b) => b[1] - a[1])
          .slice(0, MAX_LOTES)
          .map(([nome, n]) => ({ nome, valor: n.toLocaleString('pt-BR') }))}
      />
    </div>
  );
};
