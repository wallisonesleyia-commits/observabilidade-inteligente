-- Rode antes de cada demonstração. Só altera dados fictícios:
-- 1) traz os logs para o momento atual; 2) encerra incidentes abertos em testes; 3) expira pedidos pendentes.
update execution_logs
set started_at = started_at + (now() - (select max(started_at) from execution_logs));

update incidents
set status = 'resolvido', resolved_at = now(),
    root_cause = coalesce(root_cause, 'Incidente de teste.'),
    resolution = coalesce(resolution, 'Encerrado na preparação da demonstração.')
where status = 'aberto';

update action_requests set status = 'expirada' where status = 'pendente';
