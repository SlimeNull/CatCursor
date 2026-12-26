// Mirror desktop.js input for a half-second stroke followed by a pause.
require('../Resources/cat.js');
for (const fps of [60,120]) {
    for (const [x,y] of [[240,0],[-240,0],[0,-240],[0,240],[-240,90],[150,-170],[160,100]]) {
        const cat = CatController.create({x:550, y:400, scale:0.78});
        cat.setBounds(1200,900);
        const events = {};
        const steps = [0,0,0,0], lifted = [false,false,false,false];
        for (let frame = 0; frame < 5*fps; frame++) {
            const now = 1000*frame/fps;
            if (frame <= fps/2) cat.pointerMove(550+2*x*frame/fps,400+2*y*frame/fps,now);
            const {pose} = cat.update(1/fps,now);
            const t = frame/fps - 0.5;
            if (t > 0.5 && cat.state !== 'sit' && events.sit === undefined) {
                ['legFL','legFR','legBL','legBR'].forEach((key, i) => {
                    const up = pose[key].y > 0.1;
                    if (up && !lifted[i]) steps[i]++;
                    lifted[i] = up;
                });
            }
            if (cat.state === 'sit') {
                events.sit ??= t;
                if (pose.pelvis.y < 21) events.half ??= t;
                if (pose.pelvis.y < 14.1) events.seated ??= t;
            }
            if (cat.state === 'lieDown') events.lieDown ??= t;
            if (cat.state === 'sleep') events.sleep ??= t;
        }
        console.log(JSON.stringify({fps,x,y,steps,...events}));
    }
}
