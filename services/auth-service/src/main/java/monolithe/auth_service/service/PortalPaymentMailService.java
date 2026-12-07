package monolithe.auth_service.service;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import monolithe.auth_service.repository.PortalPaymentMailRepository;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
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
    @Scheduled(fixedDelay=15000,initialDelay=15000)
    public void enviarPendientes() {
        for(int i=0;i<5;i++) {
            var aviso=repository.reservar();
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
            repository.finalizar(a,resultado);
        }
    }
}
