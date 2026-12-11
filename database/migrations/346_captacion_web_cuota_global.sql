-- Límite compartido entre instancias CMS y entre los dos formularios públicos.
BEGIN;
CREATE TABLE sgi_captacion_privada.cuota_global_web (
 unico boolean PRIMARY KEY DEFAULT true CHECK(unico),
 minuto timestamptz NOT NULL, hora timestamptz NOT NULL,
 n_minuto integer NOT NULL CHECK(n_minuto BETWEEN 0 AND 30),
 n_hora integer NOT NULL CHECK(n_hora BETWEEN 0 AND 300)
);
ALTER TABLE sgi_captacion_privada.cuota_global_web ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_captacion_privada.cuota_global_web FROM PUBLIC,anon,authenticated,sigi_cms_user;
INSERT INTO sgi_captacion_privada.cuota_global_web VALUES(true,'epoch','epoch',0,0);
CREATE FUNCTION sgi_captacion_privada.limitar_consulta_global() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE actual timestamptz:=clock_timestamp(); m timestamptz; h timestamptz; nm integer; nh integer;
BEGIN
 -- Sin espera por cola de solicitudes: rechazar saturación antes de insertar.
 IF NOT pg_try_advisory_xact_lock(hashtextextended('monolithe:captacion:cuota-global:v1',0)) THEN
  RAISE EXCEPTION 'LEAD_LIMITE|Capacidad temporal agotada.';
 END IF;
 m:=date_trunc('minute',actual); h:=date_trunc('hour',actual);
 SELECT CASE WHEN minuto=m THEN n_minuto ELSE 0 END,CASE WHEN hora=h THEN n_hora ELSE 0 END
 INTO STRICT nm,nh FROM sgi_captacion_privada.cuota_global_web WHERE unico;
 IF nm>=30 OR nh>=300 THEN RAISE EXCEPTION 'LEAD_LIMITE|Capacidad temporal agotada.'; END IF;
 UPDATE sgi_captacion_privada.cuota_global_web SET minuto=m,hora=h,n_minuto=nm+1,n_hora=nh+1 WHERE unico;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION sgi_captacion_privada.limitar_consulta_global() FROM PUBLIC,anon,authenticated,sigi_cms_user;
CREATE TRIGGER trg_captacion_cuota_global BEFORE INSERT ON public.cms_consultas_web
 FOR EACH ROW EXECUTE FUNCTION sgi_captacion_privada.limitar_consulta_global();
COMMIT;
