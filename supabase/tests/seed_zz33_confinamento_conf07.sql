-- 15 currais ZZ33 ativos para validar CONF-07 (busca/filtros/exportação sobre todos os currais, não só a página de 12).
INSERT INTO confinamento (tenant_id, fazenda_id, nome_curral, data_inicio, status, capacidade_animais, dof_alvo)
SELECT '95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b',
       'ZZ33 Curral ' || lpad(g::text,2,'0'), current_date - (g*3), 'active', 10, 100
  FROM generate_series(1,15) g;
