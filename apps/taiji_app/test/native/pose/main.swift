import Foundation
func check(_ value: Bool, _ name: String) { if !value { fatalError(name) } }
let c = PoseCycleCounter()
func hold(_ phase: String?, _ start: Double) { for i in 0...6 { c.update(phase:phase,timestamp:start+Double(i)*0.1) } }
hold("low",0); hold("raised",1); hold("low",2)
check(c.cycles == 1,"one stable low-raised-low cycle")
hold("low",3);hold("low",4);check(c.cycles == 1,"stationary must not count")
hold("raised",5);hold(nil,6);hold("low",7);check(c.cycles == 1,"occlusion breaks cycle")
hold("raised",8);hold("low",9);check(c.cycles == 2,"new valid cycle after occlusion")
c.resetTracking();hold("raised",10);hold("low",11);check(c.cycles == 2,"resume cannot complete a paused half cycle")
c.update(phase:"raised",timestamp:12);c.update(phase:"low",timestamp:12.1);check(c.cycles == 2,"jitter must not count")
print("PASS stable cycles, static, occlusion, resume and jitter")
