package monolithe.auth_service.service;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import monolithe.auth_service.repository.PortalPaymentMailRepository;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

/** Entrega fuera de la transacción financiera, con reintentos y sin datos personales en logs. */
@Service
@Slf4j
@RequiredArgsConstructor
@ConditionalOnProperty(name="security.mail.portal-payment-enabled",havingValue="true")
public class PortalPaymentMailService {
    private final PortalPaymentMailRepository repository;
    private final EmailService correo;
    @Value("${security.mail.portal-payment-test-recipient:}") private String destinatarioPrueba;
    @Value("${security.mail.portal-payment-retry-code:}") private String codigoRecuperacion;
    private boolean recuperacionIntentada;
    @Scheduled(fixedDelay=15000,initialDelay=15000)
    public void enviarPendientes() {
        String destino=destinatarioPrueba==null||destinatarioPrueba.isBlank()?null:destinatarioPrueba.strip();
        if(codigoRecuperacion!=null&&!codigoRecuperacion.isBlank()&&!recuperacionIntentada) {
            if(destino==null) { log.warn("PORTAL_PAGO_CORREO_RECUPERACION_REQUIERE_DESTINATARIO"); return; }
            int n=repository.recuperarOmitido(codigoRecuperacion.strip(),destino);
            recuperacionIntentada=true;
            log.info("PORTAL_PAGO_CORREO_RECUPERACION avisos={}",n);
        }
        for(int i=0;i<5;i++) {
            var aviso=destino==null?repository.reservar():repository.reservar(destino);
            if(aviso.isEmpty()) return;
            var a=aviso.get();
            if(a.destinatario()==null||a.destinatario().isBlank()) {
                repository.finalizar(a,"OMITIDO");
                log.info("PORTAL_PAGO_CORREO_OMITIDO aviso={}",a.id());
                continue;
            }
            String resultado;
            try {
                correo.enviarAvisoPagoPortal(a);
                resultado="ENVIADO";
            } catch(IllegalArgumentException e) {
                resultado="OMITIDO";
            } catch(RuntimeException e) {
                resultado="FALLO";
                log.warn("PORTAL_PAGO_CORREO_FALLO aviso={} intento={} tipo={}",a.id(),a.intento(),e.getClass().getSimpleName());
            }
            boolean finalizado=repository.finalizar(a,resultado);
            if("ENVIADO".equals(resultado)&&finalizado) log.info("PORTAL_PAGO_CORREO_ACEPTADO aviso={} evento={} intento={}",a.id(),a.evento(),a.intento());
        }
    }
}
