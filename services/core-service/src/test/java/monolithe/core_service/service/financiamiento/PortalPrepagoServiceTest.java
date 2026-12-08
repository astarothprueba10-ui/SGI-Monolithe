package monolithe.core_service.service.financiamiento;

import java.math.BigDecimal;
import monolithe.core_service.dto.PortalSimularPrepagoRequest;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.json.JsonMapper;
import static monolithe.core_service.service.financiamiento.MotorAmortizacionAnticipada.Modalidad.*;
import static org.junit.jupiter.api.Assertions.*;

class PortalPrepagoServiceTest {
    @Test void calculaConBaseServidorYAdvierteCorteHipotetico() {
        JsonMapper mapper = JsonMapper.builder().build();
        var service = new PortalPrepagoService(null, mapper);
        var base = mapper.readTree("""
                {"idVenta":1,"idPlan":2,"version":1,"moneda":"PEN",
                 "fechaCorteHipotetica":"2027-01-01","fechaConsulta":"2027-01-15",
                 "capitalPendiente":1000,"interesFuturoOriginal":0,"cuotaReferencia":250,
                 "tasaNominalAnualPct":0,"vencimientos":["2027-02-01","2027-03-01","2027-04-01","2027-05-01"]}
                """);
        var r = service.calcular(base, new PortalSimularPrepagoRequest(1L,new BigDecimal("500"), REDUCIR_PLAZO));
        assertFalse(r.vinculante());
        assertEquals(2,r.resultado().cuotas().size());
        assertEquals(0,new BigDecimal("500").compareTo(r.resultado().capitalPendiente()));
        assertEquals(0,BigDecimal.ZERO.compareTo(r.ahorroEstimado()));
    }
}
