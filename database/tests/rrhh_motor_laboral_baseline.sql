-- Captura la salida exacta de ambos motores antes de sustituir el cálculo común.
CREATE TEMP TABLE rrhh_motor_baseline AS
SELECT 'GENERAL'::text canal,w.id_trabajador id,p.periodo,sgi_asesores_privado.preliquidar_trabajador(w.id_trabajador,p.periodo,NULL) datos
FROM public.rrhh_trabajadores w CROSS JOIN (SELECT (date_trunc('month',rrhh_contratos_privado.hoy())-interval '1 month')::date periodo) p
WHERE w.codigo='QA-LIQ'
UNION ALL SELECT 'COMERCIAL',31,p.periodo,sgi_asesores_privado.preliquidar(31,p.periodo,NULL)
FROM (SELECT date_trunc('month',rrhh_contratos_privado.hoy())::date periodo) p;
