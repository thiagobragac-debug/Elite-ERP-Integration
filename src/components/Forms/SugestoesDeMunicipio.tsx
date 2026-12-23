import React, { useEffect, useState } from 'react';
import { carregarMunicipios, sugerirMunicipios } from '../../utils/municipios';

/** `<datalist>` de municípios para campos de praça: grafia única evita oferta fora do preço. */
export const SugestoesDeMunicipio: React.FC<{
  id: string;
  termo: string;
  /** praças já usadas, sempre oferecidas */
  extras?: (string | null | undefined)[];
  /** quando o estado é um campo à parte: filtra por ele e sugere só o nome */
  uf?: string | null;
  soNome?: boolean;
}> = ({ id, termo, extras = [], uf, soNome }) => {
  const [lista, setLista] = useState<string[]>([]);
  useEffect(() => {
    let vivo = true;
    void carregarMunicipios().then((l) => vivo && setLista(l));
    return () => {
      vivo = false;
    };
  }, []);
  const achados = sugerirMunicipios(lista, termo, uf).map((m) => (soNome ? m.slice(0, -3) : m));
  const opcoes = [...new Set([...extras, ...achados].filter(Boolean) as string[])];
  return (
    <datalist id={id}>
      {opcoes.map((m) => (
        <option key={m} value={m} />
      ))}
    </datalist>
  );
};
