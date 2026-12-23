/// The library's tags for what Apple's classifier sees. Its labels are in
/// English, and the same on every device with the same system.
enum TagNames {
    /// - Parameter labels: the classifier's, such as `sand_dune`. Those that
    ///   aren't in the list say too little, such as `structure` or `chair`.
    static func tags(for labels: [String]) -> [String] { Set(labels.compactMap { names[$0] }).sorted() }

    /// A tag such as `Nature/Sand Dune` for each label.
    static let names: [String: String] = {
        var result: [String: String] = [:]
        for (group, labels) in groups {
            for entry in labels.split(whereSeparator: \.isWhitespace) {
                let parts = entry.split(separator: "="), label = String(parts[0])
                let words = (parts.count > 1 ? parts[1] : parts[0]).split(separator: "_")
                result[label] = group + "/" + words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
            }
        }
        return result
    }()

    /// The labels of each group, with another name where the label isn't one.
    private static let groups: [(String, String)] = [
        ("Animals", """
            alligator_crocodile=Crocodile angelfish ant barnacle barracuda bear bee beehive bird birdhouse bison boar bobcat butterfly camel
            cat adult_cat=Cat kitten caterpillar centipede chameleon cheetah chinchilla clownfish cockatoo cougar cow coyote_wolf=Wolf crab
            deer dinosaur dog australian_shepherd=Dog basenji=Dog basset=Dog beagle=Dog bernese_mountain=Dog bichon=Dog bulldog=Dog
            chihuahua=Dog collie=Dog corgi=Dog dachshund=Dog dalmatian=Dog doberman=Dog german_shepherd=Dog greyhound=Dog hound=Dog husky=Dog
            irish_wolfhound=Dog jack_russell_terrier=Dog malamute=Dog malinois=Dog mastiff=Dog newfoundland=Dog pitbull=Dog pomeranian=Dog
            poodle=Dog pug=Dog retriever=Dog ridgeback=Dog rottweiler=Dog saint_bernard=Dog schnauzer=Dog setter=Dog sheepdog=Dog spaniel=Dog
            terrier=Dog vizsla=Dog weimaraner=Dog dolphin donkey dove dragonfly eagle elephant elk ferret fish fishtank=Aquarium flamingo fox
            frog gecko gerbil giraffe goat goldfish gull guppy hamster hedgehog heron hippopotamus horse hummingbird hyena iguana insect
            jellyfish kangaroo koala koi ladybug lemur leopard lion lionfish lizard llama lobster lynx millipede monitor_lizard=Lizard moose
            moth nest ostrich otter owl oyster panda parakeet parrot peacock peregrine=Falcon pelican penguin pig pigeon porcupine
            prairie_dog puffer_fish puffin python=Snake rabbit raccoon raptor=Bird_Of_Prey rat rattlesnake=Snake raven rhinoceros sandpiper
            scorpion seahorse seal sealion=Sea_Lion shark sheep skunk snail snake sparrow spider spiderweb squirrel starfish stingray stork
            sunfish swan swordfish tiger toad tortoise toucan turtle urchin=Sea_Urchin vulture walrus whale woodpecker worm zebra
            """),
        ("Food", """
            almond apple apricot artichoke asparagus avocado bacon bagel baklava banana beer beet bell_pepper berry=Berries biryani biscotti
            blackberry blueberry bread white_bread=Bread broccoli brownie bruschetta bubble_tea burrito cake cake_regular=Cake
            candy candy_cane cantaloupe=Melon caprese carrot casserole cauliflower cereal cheese cheesecake cherry chestnut chocolate
            citrus_fruit cocktail coconut coffee coleslaw cookie corn crepe croissant cucumber cupcake curry dessert donut dumpling durian
            easter_egg edamame egg eggplant falafel fig flan fondue fried_chicken fried_egg fries fruit fruitcake garlic gingerbread grape=Grapes
            grapefruit grilled_chicken guacamole guava gyoza ham hamburger honey honeydew=Melon hotdog=Hot_Dog hummus ice_cream
            jello jelly juice kebab kiwi lemon lettuce lime liquor lollipop lychee mandarine=Mandarin mango margarita marshmallow martini
            meat meatball melon milkshake mojito muffin mushroom mussel naan nachos nectarine nut=Nuts oatmeal omelet onion oranges=Orange paella pancake
            papaya passionfruit=Passion_Fruit pasta pastry pea=Peas peach peanut pear pecan pepperoni persimmon pickle pie pierogi pineapple
            pistachio pita pizza plum pomegranate popcorn popsicle potato pretzel pudding pumpkin quesadilla ramen raspberry red_wine=Wine
            rhubarb rice risotto salad salami salmon samosa sandwich sangria satay sauerkraut sausage scallop scone scrambled_eggs seafood
            shawarma smoothie soda souffle soup souvlaki spaghetti spareribs=Ribs sparkling_wine spinach springroll=Spring_Roll steak stir_fry
            strawberry strudel sushi taco tapas tea_drink=Tea tempura tequila tiramisu tomato tortilla vegetable=Vegetables waffle watermelon
            wedding_cake white_wine=Wine wine wine_bottle=Wine wonton yogurt zucchini
            """),
        ("Nature", """
            aurora beach blossom blue_sky bonsai cactus canyon cave chrysanthemum clover cliff cloudy=Clouds coral_reef creek daffodil dahlia
            daisy dandelion desert evergreen farm ferns=Fern fire flower flower_arrangement=Bouquet bouquet foliage forest garden geyser
            glacier grass haze hill iceberg island ivy jungle lake lightning thunderstorm lily marigold moon moss mountain mangrove
            night_sky maple_tree=Maple oak_tree=Oak ocean orchard orchid palm_tree petunia poinsettia rainbow rice_field river rocks rose sand_dune seashell
            seaweed sequoia shore=Coast snow blizzard=Snow storm sun sunflower sunset_sunrise=Sunset tornado tree tulip underwater
            vineyard volcano water_body=Water waterfall wetland wheat willow
            """),
        ("Places", """
            airport alley amusement_park rollercoaster=Amusement_Park aquarium arena auditorium balcony bar barn bathroom_room=Bathroom bedroom belltower=Bell_Tower bridge
            casino castle cellar cityscape classroom clock_tower=Bell_Tower crosswalk dam dining_room dome fairground ferris_wheel fountain
            golf_course grave greenhouse harbour=Harbor hospital house_single=House igloo interior_shop=Shop kitchen_room=Kitchen library lighthouse living_room megalith
            monument museum nightclub obelisk park pergola pier playground pool porch pyramid railroad restaurant ruins shipyard
            skatepark=Skate_Park skyscraper stadium stained_glass statue storefront=Shop street theater tower train_station trail tunnel
            watermill wind_turbine windmill zoo
            """),
        ("Activities", """
            airshow archery badminton ballet baseball basketball bodyboard=Bodyboarding bowling boxing breakdancing=Dancing bullfighting bungee=Bungee_Jumping
            camping canoe=Canoeing cheerleading chess cricket_sport=Cricket cycling dancing deejay=DJ diving dressage=Horse_Riding
            equestrian=Horse_Riding fencing_sport=Fencing fishing football frisbee go_kart=Go_Karting golf gymnastics hangglider=Hang_Gliding
            hiking hockey hula hunting ice_skating jigsaw=Puzzle puzzles=Puzzle juggling karaoke kayak=Kayaking kickboxing kiteboarding martial_arts
            motocross motorsport=Motor_Racing paintball parasailing ping_pong=Table_Tennis poker polo rafting rock_climbing rodeo rollerskating
            rowboat=Rowing rugby scuba=Diving sewing skateboarding skiing skydiving sledding snorkeling snowboarding snowball snowman soccer softball
            squash_sport=Squash sumo sunbathing surfing swimming tennis volleyball wakeboarding waterpolo=Water_Polo windsurfing workout wrestling
            yoga
            """),
        ("Events", """
            birthday_cake=Birthday bride=Wedding bridesmaid=Wedding groom=Wedding wedding wedding_dress=Wedding carnival ceremony
            christmas_decoration=Christmas christmas_tree=Christmas santa_claus=Christmas circus concert conference dragon_parade=Parade fireworks
            graduation jack_o_lantern=Halloween parade
            """),
        ("Vehicles", """
            airplane ambulance atv=Quad automobile=Car car convertible=Car limousine=Car sportscar=Car suv=Car backhoe=Digger barge=Boat bicycle boat
            bulldozer bus cableway=Cable_Car chairlift cruise_ship=Ship firetruck=Fire_Engine forklift formula_one_car=Race_Car helicopter
            balloon_hotair=Hot_Air_Balloon houseboat jeep=Car jetski=Jet_Ski monorail=Train motorcycle motorhome=Camper parachute police_car
            rickshaw rocket sailboat scooter semi_truck=Truck snowmobile speedboat=Boat streetcar=Tram tractor train_real=Train tramway=Tram
            tricycle truck van warship=Ship yacht
            """),
        ("Things", """
            accordion balloon board_game bongo_drum=Drum book camera candle carousel cello chandelier clarinet clock coin=Coins computer costume decoration
            disco_ball doll drone_machine=Drone drum figurine flag flute gamepad=Video_Game gift graffiti guitar harp jacuzzi=Hot_Tub jewelry kimono kite lantern laptop
            medal microphone money musical_instrument orchestra organ_instrument=Organ origami painting piano play_card=Playing_Cards
            sandcastle saxophone scarecrow skeleton skull solar_panel stroller stuffed_animals=Soft_Toy surfboard sword tattoo telescope television tent
            toy train_toy=Toy_Train tripod trombone trophy trumpet tuba typewriter ukulele umbrella vehicle_toy=Toy_Car videogame=Video_Game violin
            wheelchair xylophone
            """),
        ("Documents", """
            chart checkbook=Check diagram document envelope handwriting illustrations=Drawing license_plate magazine map
            newspaper passport printed_page=Document receipt screenshot sticky_note ticket whiteboard credit_card
            """),
        ("People", "baby crowd"),
    ]
}
