-- EXCLUSIVAMENTE para una base local aislada llamada sgi_monolithe_test.
-- No es una migración. No ejecutar en Supabase compartido ni publicar datos de pago.
-- Activación expresa en la misma sesión: SET sgi.test_fixture_mode = 'on';
BEGIN;
DO $fixture$
DECLARE actor bigint; moneda integer;
BEGIN
 IF current_database()<>'sgi_monolithe_test' OR current_setting('sgi.test_fixture_mode',true) IS DISTINCT FROM 'on'
 THEN RAISE EXCEPTION 'Solo se permiten fixtures en la base aislada de pruebas.'; END IF;
 SELECT id_usuario INTO actor FROM public.seg_usuarios
 WHERE public.fn_fin_gerencia_configura_cuentas_v1(id_usuario) ORDER BY id_usuario LIMIT 1;
 IF actor IS NULL THEN RAISE EXCEPTION 'Se requiere un usuario de Gerencia de pruebas.'; END IF;
 SELECT id_moneda INTO STRICT moneda FROM public.cfg_monedas WHERE codigo='PEN' AND activo;
 WITH fixtures(codigo,nombre,entidad,tipo,numero) AS (VALUES
  ('FIXTURE-BCP-PEN','BCP','BCP','BANCO','000000000001'),
  ('FIXTURE-INTERBANK-PEN','Interbank','Interbank','BANCO','000000000002'),
  ('FIXTURE-BBVA-PEN','BBVA','BBVA','BANCO','000000000003'),
  ('FIXTURE-NACION-PEN','Banco de la Nación','Banco de la Nación','BANCO','000000000004'),
  ('FIXTURE-YAPE-PLIN-PEN','Yape / Plin','Yape / Plin','BILLETERA_DIGITAL','900000000')
 ), creadas AS (
 INSERT INTO public.fin_cuentas_financieras(id_tipo_cuenta_financiera,id_moneda,codigo,nombre,entidad_financiera,numero_cuenta,cci,titular,permite_ingresos,permite_egresos,observaciones,activo,id_usuario_registro)
 SELECT t.id_tipo_cuenta_financiera,moneda,f.codigo,f.nombre,f.entidad,f.numero,NULL,'Titular sintético de ensayo',true,false,'FIXTURE LOCAL: identificadores sintéticos, no corresponden a cuentas verificadas. No efectuar transferencias.',true,actor
 FROM fixtures f JOIN public.cfg_tipos_cuenta_financiera t ON t.codigo=f.tipo AND t.activo
 ON CONFLICT(codigo) DO NOTHING RETURNING id_cuenta_financiera,codigo,id_tipo_cuenta_financiera,numero_cuenta
 )
 INSERT INTO public.fin_cuentas_receptoras_auditoria_v1(id_cuenta_financiera,id_actor,accion,codigo_cuenta,tipo_cuenta,moneda,ultimos_cuatro)
 SELECT c.id_cuenta_financiera,actor,'CREACION_CUENTA',c.codigo,t.codigo,'PEN',right(c.numero_cuenta,4)
 FROM creadas c JOIN public.cfg_tipos_cuenta_financiera t USING(id_tipo_cuenta_financiera);
END $fixture$;
COMMIT;
