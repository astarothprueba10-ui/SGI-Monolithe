package monolithe.auth_service.service;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import monolithe.auth_service.repository.PortalRejectionMailRepository;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

/** El correo se entrega después del commit del rechazo. No afecta la conciliación financiera. */
@Service
@Slf4j
@RequiredArgsConstructor
@ConditionalOnProperty(name="security.mail.portal-rejection-enabled",havingValue="true")
public class PortalRejectionMailService {
    private final PortalRejectionMailRepository repository;
    private final EmailService correo;
    @Scheduled(fixedDelay=15000,initialDelay=15000)
    public void enviarPendientes() {
        for(int i=0;i<5;i++) {
            var aviso=repository.reservar();
            if(aviso.isEmpty()) return;
            var a=aviso.get();
            if(a.destinatario()==null||a.destinatario().isBlank()) {
                repository.finalizar(a,"OMITIDO");
                log.info("PORTAL_RECHAZO_CORREO_OMITIDO voucher={}",a.voucher());
                continue;
            }
            String resultado;
            try {
                correo.enviarRechazoComprobantePortal(a);
                resultado="ENVIADO";
            } catch(IllegalArgumentException e) {
                resultado="OMITIDO";
            } catch(RuntimeException e) {
                resultado="FALLO";
                log.warn("PORTAL_RECHAZO_CORREO_FALLO voucher={} intento={} tipo={}",a.voucher(),a.intento(),e.getClass().getSimpleName());
            }
            repository.finalizar(a,resultado);
        }
    }
}
