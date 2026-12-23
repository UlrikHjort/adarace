--  AdaRace: a driving simulator in Ada
--  Copyright (c) 2026 Ulrik Hørlyk Hjort
--  SPDX-License-Identifier: MIT
--
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Numerics.Elementary_Functions;
with Ada.Numerics.Float_Random;
with Ada.Streams.Stream_IO;

with Track;

package body Session is

   use Ada.Numerics.Elementary_Functions;
   use Vehicle;
   use type Track.Surface_Kind;
   use type Track.Note_Kind;

   Pi : constant := 3.14159_26535;

   type AI_State is record
      Skill     : Float := 0.95;
      Rush_Until : Float := -1.0;   --  a mistake under way: on until this S
      Last_Roll  : Float := 0.0;    --  where the dice were last thrown
      Offset    : Float := 0.0;   --  lateral, avoiding others
      Stuck_T   : Float := 0.0;
      Inputs    : Vehicle.Inputs;
      Throttle_I : Float := 0.0;
      --  An endurance race: in for fuel
      Pit_Want  : Boolean := False;
      Pit_Side  : Float := 0.0;    --  0 on the line .. 1 in the pit lane
      Service_T : Float := 0.0;    --  seconds still standing in the box
      Served    : Boolean := False;
      Stops     : Natural := 0;
   end record;

   AI : array (Car_Index) of AI_State;
   Tick : Natural := 0;
   Dice : Ada.Numerics.Float_Random.Generator;

   --  Lap being driven, for the ghost and the delta
   Cur_Ghost  : constant Ghost_Access := new Ghost_Array;
   Cur_Frames : Natural := 0;
   Delta_Size : constant := 4000;
   type Delta_Table is array (0 .. Delta_Size) of Float;   --  time at each point of the lap
   type Delta_Access is access Delta_Table;
   Cur_Delta, Best_Delta : Delta_Access;

   function Clamp (V, Lo, Hi : Float) return Float is
     (Float'Max (Lo, Float'Min (Hi, V))) with Inline;

   Parked : Float := 0.0;

   function Character_Of (I : Car_Index) return Character is
     (case I is
         when 2 => (Pace => 0.012, Aggression => 0.3, Defence => 0.5, Mistakes => 0.05, Fatigue => 0.002),
         when 3 => (Pace => 0.006, Aggression => 0.9, Defence => 0.3, Mistakes => 0.30, Fatigue => 0.003),
         when 4 => (Pace => 0.000, Aggression => 0.4, Defence => 0.95, Mistakes => 0.10, Fatigue => 0.002),
         when 5 => (Pace => 0.004, Aggression => 0.2, Defence => 0.4, Mistakes => 0.04, Fatigue => 0.008),
         when 6 => (Pace => -0.004, Aggression => 1.0, Defence => 0.6, Mistakes => 0.45, Fatigue => 0.004),
         when 7 => (Pace => -0.008, Aggression => 0.5, Defence => 0.5, Mistakes => 0.12, Fatigue => 0.003),
         when 8 => (Pace => -0.012, Aggression => 0.6, Defence => 0.7, Mistakes => 0.15, Fatigue => 0.005),
         when others => (Pace => 0.0, Aggression => 0.0, Defence => 0.0, Mistakes => 0.0, Fatigue => 0.0));

   function VSC_On return Boolean is (Time < VSC_Until);
   function VSC_Pace return Float is (0.6);

   Stopped_T : array (Car_Index) of Float := (others => 0.0);
   Too_Fast_T : Float := 0.0;

   --  In the pit lane or its box: standing there is no incident
   function In_Pits (K : Car_Index) return Boolean is
      Idx : Natural;
      T, D : Float;
      Hint : Natural := Cars (K).Hint;
   begin
      Track.Locate (Float (Cars (K).X), Float (Cars (K).Z), Hint, Idx, T, D);
      return Track.In_Pit_Lane (Idx, D) or else Track.In_Pit_Box (Idx, D);
   end In_Pits;

   --  An endurance race: how long a lap takes on the AI's line, and so how
   --  many laps are left in the time, and the fuel for them
   Lap_Est : Float := 90.0;
   Flag_Out : Boolean := False;

   function Time_Left return Float is
     (if Config.Minutes = 0 or else Flag_Out then 0.0
      else Float'Max (0.0, Float (Config.Minutes) * 60.0 - Time));

   function Laps_To_Go (I : Car_Index) return Natural is
     (if Config.Minutes = 0 then Natural'Max (0, Config.Laps - Laps (I).Lap)
      else Natural (Float'Ceiling (Time_Left / Lap_Est)) + 1);

   --  Enough for that many laps, and a little over; what the tank takes
   function Fuel_For_Laps (N : Natural) return Float is
     (Float'Min (Vehicle.Tank,
                 2.0 + Float (N) * 1.08 * Track.Length / 1000.0 * Vehicle.Fuel_Per_Km (Config.Kind)));

   --  Every twentieth of a second: has someone stopped on the circuit?
   procedure Watch_Race is
   begin
      if Config.Mode /= Race or else not Lights_Out then
         return;
      end if;
      for K in 1 .. Car_Count loop
         declare
            L : Lap_Info renames Laps (K);
         begin
            if not L.On_Grid and then not L.Finished and then Speed (Cars (K)) < 3.0
              and then not In_Pits (K)
            then
               Stopped_T (K) := Stopped_T (K) + 0.05;
               if Stopped_T (K) > 1.5 then
                  Yellow_S := Track.Samples (Cars (K).Hint).S;
                  Yellow_Until := Time + 12.0;
               end if;
               if Stopped_T (K) > 5.0 and then not VSC_On then
                  VSC_Until := Time + 25.0;
               end if;
            else
               Stopped_T (K) := 0.0;
            end if;
            if Cars (K).Impact > 16.0 then
               Yellow_S := Track.Samples (Cars (K).Hint).S;
               Yellow_Until := Time + 12.0;
            end if;
         end;
      end loop;
      if Time > Yellow_Until then
         Yellow_S := -1.0;
      end if;
      --  The player under the safety car: too fast for long, five seconds
      if VSC_On and then not Laps (1).Finished then
         if Speed (Cars (1)) > VSC_Pace * Track.Samples (Cars (1).Hint).Line_V + 3.0 then
            Too_Fast_T := Too_Fast_T + 0.05;
            if Too_Fast_T > 2.0 then
               Laps (1).Penalty := Laps (1).Penalty + VSC_Penalty;
               Too_Fast_T := 0.0;
            end if;
         else
            Too_Fast_T := Float'Max (0.0, Too_Fast_T - 0.05);
         end if;
      end if;
   end Watch_Race;

   function AI_Drives (I : Car_Index) return Boolean is
     (not (Config.Online and then I = 2)
      and then ((I > 1 and then not (Config.Two_Players and then I = 2))
                or else Config.Mode = Demo or else Force_AI));

   function Suffix_Of (Road : Positive; Kind : Vehicle.Car_Kind;
                       Weather : Weather_Kind; Season : Season_Kind) return String is
     (Track.Key (Road) & "_" & Vehicle.Car_Kind'Image (Kind)
      --  A lap in the rain is not to be held against one in the sun
      & (if Weather = Clear then "" else "_" & Weather_Kind'Image (Weather))
      & (if Season = Winter then "_WINTER" else ""));

   function Folder return String is
     ((if Ada.Environment_Variables.Exists ("HOME")
       then Ada.Environment_Variables.Value ("HOME") else ".") & "/.local/share/adarace");

   function Save_Name return String is
     (Folder & "/best_" & Suffix_Of (Track.Loaded, Config.Kind, Config.Weather, Config.Season) & ".lap");

   function Sections_File return String is
     (Folder & "/sections_" & Suffix_Of (Track.Loaded, Config.Kind, Config.Weather, Config.Season)
      & ".txt");

   function Record_Time (Road : Positive; Kind : Vehicle.Car_Kind;
                         Weather : Weather_Kind; Season : Season_Kind) return Float is
      use Ada.Streams.Stream_IO;
      F : File_Type;
      N : constant String := Folder & "/best_" & Suffix_Of (Road, Kind, Weather, Season) & ".lap";
      T : Float := 0.0;
   begin
      if Ada.Directories.Exists (N) then
         Open (F, In_File, N);
         Float'Read (Stream (F), T);
         Close (F);
      end if;
      return (if T > 0.0 and then T < 100_000.0 then T else 0.0);
   exception
      when others =>
         if Is_Open (F) then
            Close (F);
         end if;
         return 0.0;
   end Record_Time;

   --  Records used to be kept by the circuit's number in the folder, which
   --  another road could change: those found take the circuit's name, once
   Adopted : Boolean := False;

   procedure Adopt_Old_Records (Again : Boolean := False) is
      use Ada.Directories;
      Dir : constant String := Containing_Directory (Save_Name);
      Search : Search_Type;
      Item : Directory_Entry_Type;
   begin
      if Adopted and then not Again then
         return;
      end if;
      Adopted := True;
      if not Exists (Dir) then
         return;
      end if;
      for T in 1 .. Track.Track_Count loop
         declare
            Num : constant String := T'Image;
            Old : constant String := "best_" & Num (Num'First + 1 .. Num'Last) & "_";
         begin
            Start_Search (Search, Dir, Old & "*.lap", (Ordinary_File => True, others => False));
            while More_Entries (Search) loop
               Get_Next_Entry (Search, Item);
               declare
                  Name : constant String := Simple_Name (Item);
                  To : constant String := Dir & "/best_" & Track.Key (T) & "_"
                    & Name (Name'First + Old'Length .. Name'Last);
               begin
                  if not Exists (To) then
                     Rename (Full_Name (Item), To);
                  end if;
               end;
            end loop;
            End_Search (Search);
         end;
      end loop;
   exception
      when others => null;   --  an old record left behind is no reason to stop
   end Adopt_Old_Records;

   procedure Save_Best is
      use Ada.Streams.Stream_IO;
      F : File_Type;
      N : constant String := Save_Name;
   begin
      if Config.No_Records or else Config.Practice > 0 then
         return;
      end if;
      Ada.Directories.Create_Path (Ada.Directories.Containing_Directory (N));
      Create (F, Out_File, N);
      Float'Write (Stream (F), Laps (1).Best_Time);
      Natural'Write (Stream (F), Best_Frames);
      for I in 1 .. Best_Frames loop
         Ghost_Frame'Write (Stream (F), Best_Ghost (I));
      end loop;
      Delta_Table'Write (Stream (F), Best_Delta.all);
      Close (F);
   exception
      when others => null;   --  no best lap saved is no reason to stop
   end Save_Best;

   procedure Load_Best is
      use Ada.Streams.Stream_IO;
      F : File_Type;
      N : constant String := Save_Name;
      T : Float;
   begin
      Best_Frames := 0;
      if Best_Ghost = null then
         Best_Ghost := new Ghost_Array;
         Best_Delta := new Delta_Table;
         Cur_Delta := new Delta_Table;
      end if;
      Adopt_Old_Records;
      if not Ada.Directories.Exists (N) then
         return;
      end if;
      Open (F, In_File, N);
      Float'Read (Stream (F), T);
      Natural'Read (Stream (F), Best_Frames);
      for I in 1 .. Best_Frames loop
         Ghost_Frame'Read (Stream (F), Best_Ghost (I));
      end loop;
      Delta_Table'Read (Stream (F), Best_Delta.all);
      Close (F);
      Laps (1).Best_Time := T;
   exception
      when others =>
         Best_Frames := 0;
         Laps (1).Best_Time := 0.0;
   end Load_Best;

   function Ghost_At (Time_In_Lap : Float) return Ghost_Frame is
      F : constant Float := Time_In_Lap * 20.0;
      I : constant Integer := Integer (Float'Floor (F));
   begin
      if Best_Frames < 2 or else I < 0 or else I + 2 > Best_Frames then
         return (others => 0.0);
      end if;
      declare
         A : Ghost_Frame renames Best_Ghost (I + 1);
         B : Ghost_Frame renames Best_Ghost (I + 2);
         T : constant Float := F - Float (I);
         DH : Float := B.Heading - A.Heading;
      begin
         if DH > Pi then
            DH := DH - 2.0 * Pi;
         elsif DH < -Pi then
            DH := DH + 2.0 * Pi;
         end if;
         return (A.X + (B.X - A.X) * T, A.Y + (B.Y - A.Y) * T, A.Z + (B.Z - A.Z) * T,
                 A.Heading + DH * T, A.Pitch + (B.Pitch - A.Pitch) * T,
                 A.Roll + (B.Roll - A.Roll) * T);
      end;
   end Ghost_At;

   ---------------------------------------------------------------------------
   --  The AI driver: pure pursuit along the racing line, and pedals by the
   --  speed the line allows
   ---------------------------------------------------------------------------

   procedure Drive_AI (I : Car_Index) is
      C : Car renames Cars (I);
      St : AI_State renames AI (I);
      Ch : constant Character := Character_Of (I);
      V : constant Float := C.Vx;
      Idx : Natural;
      T, D : Float;
      Sp : constant Float := Speed (C);
      Here_S : Float;
      Box_S : constant Float :=
        Float'Min (Track.Pit_To - 3.0, Track.Pit_From + 4.0 + 6.0 * Float ((I - 1) mod 8));
      In_Zone : Boolean;
   begin
      Track.Locate (Float (C.X), Float (C.Z), C.Hint, Idx, T, D);
      Here_S := Track.Samples (Idx).S;
      In_Zone := Here_S >= Track.Length - Track.Pit_Lane_In or else Here_S <= Track.Pit_Lane_Out;

      --  An endurance race: low on fuel, in at the end of the lap.  Over into
      --  the pit lane, held to its limit, a stop at the box, and back out
      if Config.Minutes > 0 and then Config.Mode = Race and then Lights_Out then
         if not St.Pit_Want and then Time_Left > Lap_Est * 0.6
           and then C.Fuel < 1.0 + 1.6 * Track.Length / 1000.0 * Fuel_Per_Km (Config.Kind)
           and then Here_S > Track.Length - Track.Pit_Lane_In - 400.0
           and then Here_S < Track.Length - Track.Pit_Lane_In - 30.0
         then
            St.Pit_Want := True;
            St.Served := False;
         end if;
         if St.Pit_Want then
            if In_Zone and then not (St.Served and then Here_S > Track.Pit_Lane_Out - 50.0
                                     and then Here_S < Track.Length / 2.0)
            then
               St.Pit_Side := Float'Min (1.0, St.Pit_Side + 0.01 * 0.7);
            else
               St.Pit_Side := Float'Max (0.0, St.Pit_Side - 0.01 * 0.7);
               if St.Served and then St.Pit_Side = 0.0 then
                  St.Pit_Want := False;
               end if;
            end if;
         end if;
         --  Standing in the box while the crew works
         if St.Service_T > 0.0 then
            St.Service_T := St.Service_T - 0.01;
            St.Inputs.Throttle := 0.0;
            St.Inputs.Brake := 1.0;
            St.Inputs.Steer := 0.0;
            if St.Service_T <= 0.0 then
               St.Service_T := 0.0;
               C.Fuel := Float'Max (C.Fuel, Fuel_For_Laps (Laps_To_Go (I)));
               for W in Wheel_Id loop
                  C.Wheels (W).Wear := 0.0;
               end loop;
               St.Served := True;
               St.Stops := St.Stops + 1;
            end if;
            return;
         end if;
         if St.Pit_Want and then not St.Served and then St.Pit_Side > 0.9
           and then Here_S < Track.Pit_Lane_Out and then abs (Here_S - Box_S) < 2.5 and then Sp < 0.6
         then
            St.Service_T := 4.0 + 0.35 * Float'Max
              (0.0, Fuel_For_Laps (Laps_To_Go (I)) - C.Fuel);
            return;
         end if;
      end if;

      --  Make room for a car just ahead, or alongside
      declare
         Want : Float := 0.0;
         Self_S : constant Float := Track.Samples (Idx).S;
      begin
         for K in 1 .. Car_Count loop
            if K /= I then
               declare
                  DS0 : constant Float := Track.Samples (Cars (K).Hint).S - Self_S;
                  DS : constant Float :=
                    (if DS0 > Track.Length / 2.0 then DS0 - Track.Length
                     elsif DS0 < -Track.Length / 2.0 then DS0 + Track.Length else DS0);
                  Closing : constant Float := Sp - Speed (Cars (K));
                  Other_D : constant Float :=
                    Float (Cars (K).X - Long_Float (Track.Samples (Cars (K).Hint).X))
                    * Track.Samples (Cars (K).Hint).RX
                    + Float (Cars (K).Z - Long_Float (Track.Samples (Cars (K).Hint).Z))
                    * Track.Samples (Cars (K).Hint).RZ;
               begin
                  if (DS > -6.0 and then DS < 12.0 + Float'Max (0.0, Closing) * 2.5) then
                     declare
                        Line_Here : constant Float := Track.Samples (Idx).Line_D;
                        Rel : constant Float := Other_D - Line_Here;
                        Room_R : constant Float := Track.Samples (Idx).W_R - Other_D;
                        Room_L : constant Float := Other_D + Track.Samples (Idx).W_L;
                     begin
                        if abs Rel < 2.8 then
                           Want := (if Room_R > Room_L then Other_D + 3.0 else Other_D - 3.0)
                             - Line_Here;
                        end if;
                     end;
                  end if;
               end;
            end if;
         end loop;
         --  Defend: a car close behind, a corner coming, cover the inside
         if Want = 0.0 and then Ch.Defence > 0.0 then
            for K in 1 .. Car_Count loop
               if K /= I then
                  declare
                     DS0 : constant Float := Track.Samples (Cars (K).Hint).S - Self_S;
                     DS : constant Float :=
                       (if DS0 > Track.Length / 2.0 then DS0 - Track.Length
                        elsif DS0 < -Track.Length / 2.0 then DS0 + Track.Length else DS0);
                     Bend : constant Float :=
                       Track.Samples (Track.Next (Idx, Integer (40.0 / Track.Spacing))).Kappa;
                  begin
                     if DS < -2.0 and then DS > -18.0 and then Speed (Cars (K)) > Sp - 1.0
                       and then abs Bend > 1.0 / 250.0
                     then
                        Want := (if Bend > 0.0 then 1.0 else -1.0) * 2.4 * Ch.Defence
                          - (Track.Samples (Idx).Line_D
                             - (if Bend > 0.0 then Track.Samples (Idx).W_R - 1.6
                                else -(Track.Samples (Idx).W_L - 1.6)))
                          * 0.0;
                     end if;
                  end;
               end if;
            end loop;
         end if;
         St.Offset := St.Offset + Clamp (Want - St.Offset, -0.03, 0.03);
      end;

      declare
         --  (a motorcycle must roll into its lean first: it looks further)
         Look : constant Float := 5.0 + (if Vehicle.Is_Bike (C.Kind) then 0.45 else 0.32)
           * Float'Max (0.0, V);
         Steps : constant Integer := Integer (Look / Track.Spacing);
         J : constant Natural := Track.Next (Idx, Steps);
         A : Track.Sample renames Track.Samples (J);
         Lane : constant Float := -(A.W_L + A.Kerb_L + Track.Pit_Wide * 0.5);
         Off : constant Float :=
           (1.0 - St.Pit_Side) * Clamp (A.Line_D + St.Offset, -(A.W_L - 1.1), A.W_R - 1.1)
           + St.Pit_Side * Lane;
         TX : constant Float := A.X + A.RX * Off - Float (C.X);
         TZ : constant Float := A.Z + A.RZ * Off - Float (C.Z);
         FX : constant Float := Sin (C.Heading);
         FZ : constant Float := -Cos (C.Heading);
         RX : constant Float := -FZ;
         RZ : constant Float := FX;
         Ahead : constant Float := TX * FX + TZ * FZ;
         Side  : constant Float := TX * RX + TZ * RZ;
         L2 : constant Float := Ahead * Ahead + Side * Side;
         Wb : constant Float := Spec.A + Spec.B;
         Curv : constant Float := 2.0 * Side / Float'Max (1.0, L2);
         Delta_A : constant Float := Arctan (Wb * Curv);
         --  Yaw the car at the rate the arc asks for, and catch a slide
         Beta : constant Float :=
           (if abs V > 3.0 then Arctan (C.Vy, abs V) else 0.0);
         Rate_Err : constant Float := Curv * Float'Max (0.0, V) - C.Rate;
         Cmd : constant Float :=
           (Delta_A + 0.25 * Beta + 0.04 * Rate_Err) / Spec.Steer_Lock;
      begin
         St.Inputs.Steer := St.Inputs.Steer
           + Clamp (Cmd - St.Inputs.Steer, -0.04, 0.04);
      end;

      --  Pedals
      declare
         Slow_Ahead : Float := 1000.0;
         Self_S : constant Float := Track.Samples (Idx).S;
      begin
         --  Brake for a car straight ahead
         for K in 1 .. Car_Count loop
            if K /= I then
               declare
                  DS0 : constant Float := Track.Samples (Cars (K).Hint).S - Self_S;
                  DS : constant Float :=
                    (if DS0 < -Track.Length / 2.0 then DS0 + Track.Length else DS0);
                  Lat : constant Float :=
                    Float (Cars (K).X - C.X) * Track.Samples (Idx).RX
                    + Float (Cars (K).Z - C.Z) * Track.Samples (Idx).RZ;
               begin
                  if DS > 0.0 and then DS < 25.0 and then abs Lat < 1.9 - 0.4 * Ch.Aggression then
                     Slow_Ahead := Float'Min
                       (Slow_Ahead,
                        Speed (Cars (K)) + Float'Max (0.0, DS - 6.0 + 2.5 * Ch.Aggression) * 0.8);
                  end if;
               end;
            end if;
         end loop;
         declare
            Look : constant Natural := Track.Next (Idx, 1 + Integer (Sp * 0.14));
            Here_S : constant Float := Track.Samples (Idx).S;
            Tired : constant Float := 1.0 - Ch.Fatigue * Float (Laps (I).Lap);
            Rushing : constant Boolean :=
              St.Rush_Until >= 0.0 and then Here_S < St.Rush_Until
              and then Here_S > St.Rush_Until - 200.0;
            Target : constant Float := Float'Min
              (Track.Samples (Look).Line_V * St.Skill * Tired
               * (1.0 + 0.012 * Ch.Aggression)
               * (if Rushing then 1.10 else 1.0)
               * (if VSC_On then VSC_Pace
                  elsif Yellow_S >= 0.0
                    and then (Yellow_S - Here_S >= 0.0 and then Yellow_S - Here_S < 300.0)
                  then 0.8
                  else 1.0),
               Slow_Ahead);
            --  In for fuel: down to the pit lane's limit, stopping at the box
            To_Box : constant Float :=
              (if Here_S <= Box_S then Box_S - Here_S
               elsif Here_S > Track.Length / 2.0 then Box_S + Track.Length - Here_S
               else -1.0);
            Pit_Cap : constant Float :=
              (if not St.Pit_Want then Float'Last
               elsif St.Served then
                 (if In_Zone then Track.Pit_Limit * 0.95 else Float'Last)
               elsif To_Box >= 0.0 and then To_Box < 400.0 then
                 Float'Min (Float'Min (Track.Pit_Limit * 0.95 + Float'Max (0.0, To_Box - Track.Pit_Lane_In) * 0.25,
                                       Float'Last),
                            Sqrt (2.0 * 4.0 * Float'Max (0.0, To_Box - 0.5)))
               else Float'Last);
            Err : constant Float := Float'Min (Target, Pit_Cap) - Sp;
         begin
            if not Lights_Out then
               St.Inputs.Throttle := 0.25;
               St.Inputs.Brake := 1.0;
            elsif Err > 0.0 then
               St.Inputs.Brake := 0.0;
               St.Inputs.Throttle := Clamp (Err * 0.5 + 0.15, 0.0, 1.0);
               --  Gentle in the slide
               declare
                  Used : constant Float := abs C.Ay / (Spec.Mu * 9.81);
               begin
                  St.Inputs.Throttle := St.Inputs.Throttle
                    * Clamp (1.25 - Used * Used, 0.15, 1.0);
               end;
               if abs C.Vy > 1.2 then
                  St.Inputs.Throttle := St.Inputs.Throttle * 0.4;
               end if;
            else
               St.Inputs.Throttle := 0.0;
               St.Inputs.Brake := Clamp (-Err * 0.3, 0.0, 1.0);
               --  Gentle on the brake too while the tyres are busy turning,
               --  and in a slide: what the corner uses, the brake cannot
               declare
                  Used : constant Float := abs C.Ay / (Spec.Mu * 9.81);
               begin
                  St.Inputs.Brake := St.Inputs.Brake * Clamp (1.3 - Used * Used, 0.3, 1.0);
               end;
               --  the more the tail steps out, the more of the brake comes off
               St.Inputs.Brake := St.Inputs.Brake * Clamp (1.25 - abs C.Vy * 0.3, 0.15, 1.0);
            end if;
         end;
      end;

      --  Now and then, at a corner coming up, the dice say: too fast into it
      declare
         Here_S : constant Float := Track.Samples (Idx).S;
         Gone : constant Float :=
           (if Here_S >= St.Last_Roll then Here_S - St.Last_Roll
            else Here_S + Track.Length - St.Last_Roll);
      begin
         if Lights_Out and then Ch.Mistakes > 0.0 and then Gone > 100.0 then
            St.Last_Roll := Here_S;
            declare
               N : constant Natural := Track.Next_Note (Here_S);
            begin
               if N > 0 and then Track.Notes (N).Kind /= Track.Crest
                 and then Track.Notes (N).S - Here_S < 120.0
                 and then Ada.Numerics.Float_Random.Random (Dice) < Ch.Mistakes * 0.1
               then
                  St.Rush_Until := Track.Notes (N).S + 40.0;
                  AI_Mistakes := AI_Mistakes + 1;
               end if;
            end;
         end if;
      end;

      --  Lost on the grass or against a wall: back on the track
      if Lights_Out and then Sp < 1.0 and then not St.Pit_Want then
         St.Stuck_T := St.Stuck_T + 0.01;
         if St.Stuck_T > 4.0 then
            declare
               S : Track.Sample renames Track.Samples (Idx);
               X : constant Float := S.X + S.RX * S.Line_D;
               Z : constant Float := S.Z + S.RZ * S.Line_D;
               Keep : constant Float := Arctan (S.TX, -S.TZ);
            begin
               Vehicle.Place (C, Config.Kind, X, Z, Keep);
               St.Stuck_T := 0.0;
            end;
         end if;
      else
         St.Stuck_T := 0.0;
      end if;
   end Drive_AI;

   ---------------------------------------------------------------------------
   --  Laps
   ---------------------------------------------------------------------------

   procedure Update_Lap (I : Car_Index) is
      C : Car renames Cars (I);
      L : Lap_Info renames Laps (I);
      S : constant Float := Track.Samples (C.Hint).S;
      Start_Line_Crossed : constant Boolean :=
        L.Last_S > Track.Length * 0.8 and then S < Track.Length * 0.2;
      Going_Back : constant Boolean :=
        L.Last_S < Track.Length * 0.2 and then S > Track.Length * 0.8;
   begin
      if Lights_Out and then not (Config.Mode = Stage and then L.Finished) then
         L.Lap_Time := L.Lap_Time + Dt;
      end if;
      if I = 1 and then Config.Mode /= Stage then
         --  All four wheels off: this lap does not count
         declare
            Off : Boolean := True;
         begin
            for W in Wheel_Id loop
               Off := Off and then
                 (C.Wheels (W).Surf = Track.Grass or else C.Wheels (W).Surf = Track.Gravel);
            end loop;
            if Off then
               L.Invalid := True;
            end if;
         end;
      end if;
      --  A stage: along the road, no short cuts, to the flying finish
      if Config.Mode = Stage and then I = 1 and then not L.On_Grid and then not L.Finished then
         if S >= L.Progress and then S < L.Progress + 60.0 then
            L.Progress := S;
         end if;
         if L.Progress >= Track.Stage_End then
            L.Finished := True;
            L.Finish_Time := L.Lap_Time;
            L.Last_Time := L.Lap_Time;
            Race_Over := True;
            if not L.Invalid and then (L.Best_Time = 0.0 or else L.Lap_Time < L.Best_Time) then
               L.Best_Time := L.Lap_Time;
               New_Best := True;
               Best_Ghost.all := Cur_Ghost.all;
               Best_Frames := Cur_Frames;
               Best_Delta.all := Cur_Delta.all;
               for K in 1 .. Delta_Size loop
                  if Best_Delta (K) < Best_Delta (K - 1) then
                     Best_Delta (K) := Best_Delta (K - 1);
                  end if;
               end loop;
               Save_Best;
            end if;
         end if;
      end if;
      if Going_Back then
         L.Last_S := S;
         return;
      end if;
      declare
         Sec : constant Natural :=
           Natural'Min (2, Natural (Float'Floor (S / Track.Length * 3.0)));
      begin
         if Sec /= L.Sector and then not Start_Line_Crossed then
            L.Sector_Times (L.Sector) := L.Lap_Time;
            L.Sector := Sec;
         end if;
      end;
      if I = 1 and then Best_Delta /= null
        and then not L.On_Grid and then not Start_Line_Crossed
        and then not (Config.Mode = Stage and then L.Finished)
      then
         declare
            Pt : constant Natural :=
              Natural'Min (Delta_Size, Natural (S / Track.Length * Float (Delta_Size)));
         begin
            Cur_Delta (Pt) := L.Lap_Time;
            if L.Best_Time > 0.0 and then Best_Delta (Pt) > 0.0 then
               L.Delta_T := L.Lap_Time - Best_Delta (Pt);
               L.Has_Delta := True;
            end if;
         end;
         --  (20 frames a second, 50 steps each)
         if Tick mod 50 = 0 and then Cur_Frames < Ghost_Max
           and then (Config.Mode /= Stage or else (Lights_Out and then not L.Finished))
         then
            Cur_Frames := Cur_Frames + 1;
            Cur_Ghost (Cur_Frames) :=
              (Float (C.X), C.Y, Float (C.Z), C.Heading, C.Pitch, C.Roll);
         end if;
      end if;
      if Start_Line_Crossed and then L.On_Grid then
         --  Rolling over the line from the grid: the first lap starts
         L.On_Grid := False;
         L.Sector := 0;
         if Config.Mode not in Race | Stage then
            L.Lap_Time := 0.0;
         end if;
         if I = 1 and then Config.Mode = Stage then
            --  The clock has been running since the lights; so has the ghost
            L.Has_Delta := False;
         elsif I = 1 then
            Cur_Frames := 0;
            Cur_Delta.all := (others => 0.0);
            L.Has_Delta := False;
            L.Invalid := False;
         end if;
      elsif Start_Line_Crossed then
         L.Lap := L.Lap + 1;
         L.Last_Time := L.Lap_Time;
         L.Sector_Times (2) := L.Lap_Time;
         L.Sector := 0;
         if I = 1 then
            Lap_Done := True;
            --  The first lap from a standing or rolling start counts too
            if Config.Mode = Demo then
               --  The AI showing off behind the menu sets no records
               null;
            elsif not L.Invalid
              and then (L.Best_Time = 0.0 or else L.Lap_Time < L.Best_Time)
            then
               L.Best_Time := L.Lap_Time;
               New_Best := True;
               Best_Ghost.all := Cur_Ghost.all;
               Best_Frames := Cur_Frames;
               Best_Delta.all := Cur_Delta.all;
               --  A point the lap skipped takes the one before it
               for K in 1 .. Delta_Size loop
                  if Best_Delta (K) < Best_Delta (K - 1) then
                     Best_Delta (K) := Best_Delta (K - 1);
                  end if;
               end loop;
               Save_Best;
            end if;
            Cur_Frames := 0;
            Cur_Delta.all := (others => 0.0);
            L.Has_Delta := False;
            L.Invalid := False;
         elsif L.Best_Time = 0.0 or else L.Lap_Time < L.Best_Time then
            L.Best_Time := L.Lap_Time;
         end if;
         L.Lap_Time := 0.0;
         --  Against the clock: once the time is up, the leader takes the flag
         --  at the line, and everyone else at theirs after it
         if Config.Mode = Race and then Config.Minutes > 0 and then not Flag_Out
           and then Time >= Float (Config.Minutes) * 60.0 and then L.Position = 1
         then
            Flag_Out := True;
         end if;
         if Config.Mode = Race and then not L.Finished
           and then (if Config.Minutes > 0 then Flag_Out else L.Lap >= Config.Laps)
         then
            L.Finished := True;
            L.Finish_Time := Time + L.Penalty;
         end if;
      end if;
      L.Last_S := S;
      L.S := S;
   end Update_Lap;

   procedure Update_Order is
      Done : array (Car_Index) of Boolean := (others => False);
   begin
      for P in 1 .. Car_Count loop
         declare
            Best : Natural := 0;
            Best_V : Float := Float'First;
         begin
            for I in 1 .. Car_Count loop
               if not Done (I) then
                  declare
                     V : constant Float :=
                       (if Laps (I).Finished
                        then 1.0E7 - Laps (I).Finish_Time
                        else Float (Laps (I).Lap) * Track.Length + Laps (I).Last_S
                             --  Still behind the line: that is before the lap, not at its end
                             - (if Laps (I).On_Grid then Track.Length else 0.0));
                  begin
                     if V > Best_V then
                        Best_V := V;
                        Best := I;
                     end if;
                  end;
               end if;
            end loop;
            Done (Best) := True;
            Laps (Best).Position := P;
         end;
      end loop;
   end Update_Order;

   ---------------------------------------------------------------------------
   --  Back in time: the whole circuit is noted twice a second
   ---------------------------------------------------------------------------

   type AI_Array is array (Car_Index) of AI_State;
   type Time_Array is array (Car_Index) of Float;

   type Moment is record
      Cars : Car_Array;
      Laps : Lap_Array;
      AI   : AI_Array;
      Stopped_T : Time_Array;
      Time, Too_Fast_T, Parked, Service_Left : Float;
      Yellow_S, Yellow_Until, VSC_Until : Float;
      Lights : Natural;
      Lights_Out, Flag_Out, Service_Offer, In_Pit_Lane : Boolean;
      Cur_Frames : Natural;
      Practice : Practice_State;
   end record;

   Moment_Every : constant := 500;   --  steps
   Moments_Kept : constant := 121;   --  a minute
   Moments : array (0 .. Moments_Kept - 1) of Moment;
   Moment_Head, Moment_Count : Natural := 0;   --  the next to write; how many held

   procedure Note_Moment is
      M : Moment renames Moments (Moment_Head);
   begin
      M.Cars := Cars;
      M.Laps := Laps;
      for I in Car_Index loop
         M.AI (I) := AI (I);
         M.Stopped_T (I) := Stopped_T (I);
      end loop;
      M.Time := Time;
      M.Too_Fast_T := Too_Fast_T;
      M.Parked := Parked;
      M.Service_Left := Service_Left;
      M.Service_Offer := Service_Offer;
      M.In_Pit_Lane := In_Pit_Lane;
      M.Yellow_S := Yellow_S;
      M.Yellow_Until := Yellow_Until;
      M.VSC_Until := VSC_Until;
      M.Lights := Lights;
      M.Lights_Out := Lights_Out;
      M.Flag_Out := Flag_Out;
      M.Cur_Frames := Cur_Frames;
      M.Practice := Practice;
      Moment_Head := (Moment_Head + 1) mod Moments_Kept;
      Moment_Count := Natural'Min (Moments_Kept, Moment_Count + 1);
   end Note_Moment;

   function Can_Rewind return Boolean is
     (Config.Mode in Hotlap | Race | Stage and then not Config.Online
      and then not Config.Two_Players and then not Config.No_Records
      and then not Laps (1).Finished and then Lights_Out and then Moment_Count > 0);

   procedure Rewind (Seconds : Float; Done : out Boolean) is
      Want : constant Float := Time - Seconds;
   begin
      Done := False;
      if not Can_Rewind then
         return;
      end if;
      --  The latest noted at or before then, or the oldest there is; what
      --  came after it never happened
      while Moment_Count > 1
        and then Moments ((Moment_Head - 1 + Moments_Kept) mod Moments_Kept).Time > Want
      loop
         Moment_Head := (Moment_Head - 1 + Moments_Kept) mod Moments_Kept;
         Moment_Count := Moment_Count - 1;
      end loop;
      declare
         M : Moment renames Moments ((Moment_Head - 1 + Moments_Kept) mod Moments_Kept);
         --  A record set meanwhile was driven, and stands
         Best_Now : constant Float := Laps (1).Best_Time;
         Section_Best : constant Float := Practice.Best;
      begin
         Cars := M.Cars;
         Laps := M.Laps;
         for I in Car_Index loop
            AI (I) := M.AI (I);
            Stopped_T (I) := M.Stopped_T (I);
         end loop;
         Time := M.Time;
         Too_Fast_T := M.Too_Fast_T;
         Parked := M.Parked;
         Service_Left := M.Service_Left;
         Service_Offer := M.Service_Offer;
         In_Pit_Lane := M.In_Pit_Lane;
         Yellow_S := M.Yellow_S;
         Yellow_Until := M.Yellow_Until;
         VSC_Until := M.VSC_Until;
         Lights := M.Lights;
         Lights_Out := M.Lights_Out;
         Flag_Out := M.Flag_Out;
         Cur_Frames := M.Cur_Frames;
         Practice := M.Practice;
         Laps (1).Best_Time := Best_Now;
         Practice.Best := Section_Best;
      end;
      Laps (1).Invalid := True;
      Practice.Invalid := True;
      Jumped := True;
      Done := True;
   end Rewind;

   ---------------------------------------------------------------------------
   --  Practising a section
   ---------------------------------------------------------------------------

   Run_Up : constant := 180.0;         --  metres before it, rolling
   Section_From, Section_Len : Float := 0.0;
   Section_Bests : Sections.Bests := (others => 0.0);

   procedure Begin_Section is
      C : Car renames Cars (1);
      From : Float := Section_From - Run_Up;
      Idx : Natural;
      H_Box : constant Boolean := Config.Assist.Mode in H_Auto_Clutch | H_Clutch;
   begin
      if From < 0.0 then
         From := From + Track.Length;
      end if;
      Idx := Natural (From / Track.Spacing) mod Track.Count;
      declare
         S : Track.Sample renames Track.Samples (Idx);
         Fuel : constant Float := C.Fuel;
         Slowest : Float := Float'Last;
      begin
         Vehicle.Place (C, Config.Kind, S.X + S.RX * S.Line_D, S.Z + S.RZ * S.Line_D,
                        Arctan (S.TX, -S.TZ));
         C.Fuel := Fuel;
         for K in 0 .. Natural (60.0 / Track.Spacing) loop
            Slowest := Float'Min (Slowest, Track.Samples (Track.Next (Idx, K)).Line_V);
         end loop;
         --  (an H-shifter's lever says which gear: from standing)
         if not H_Box then
            Vehicle.Set_Rolling (C, Player_Spec, Float'Min (45.0, 0.7 * Slowest));
         end if;
         Laps (1).Last_S := S.S;
         Laps (1).S := S.S;
      end;
      Laps (1).Lap_Time := 0.0;
      Practice.Running := False;
      Practice.Time := 0.0;
      Practice.Progress := 0.0;
      Practice.Invalid := False;
      Moment_Count := 0;
      Jumped := True;
   end Begin_Section;

   procedure Update_Practice is
      P : Practice_State renames Practice;
      C : Car renames Cars (1);
      D : Float := Track.Samples (C.Hint).S - Section_From;
      Off : Boolean := True;
   begin
      if D < 0.0 then
         D := D + Track.Length;
      end if;
      if not P.Running then
         --  Over the section's start, not still before it
         if D < 100.0 then
            P.Running := True;
            P.Time := 0.0;
            P.Progress := D;
            P.Invalid := False;
         end if;
         return;
      end if;
      P.Time := P.Time + Dt;
      for W in Wheel_Id loop
         Off := Off and then C.Wheels (W).Surf in Track.Grass | Track.Gravel;
      end loop;
      P.Invalid := P.Invalid or else Off;
      --  Along the road, no short cuts
      if D >= P.Progress and then D < P.Progress + 60.0 then
         P.Progress := D;
      end if;
      if P.Progress >= Section_Len - Track.Spacing then
         P.Last := P.Time;
         P.Last_Invalid := P.Invalid;
         P.Gain := (if P.Best > 0.0 then P.Time - P.Best else 0.0);
         if not P.Invalid and then (P.Best = 0.0 or else P.Time < P.Best) then
            P.Best := P.Time;
            Section_Bests (P.Section) := P.Time;
            Sections.Save (Sections_File, Section_Bests);
         end if;
         Begin_Section;
      end if;
   end Update_Practice;

   ---------------------------------------------------------------------------

   procedure Grid_Slot (P : Positive; X, Z, H : out Float) is
      --  Staggered rows behind the line
      Back : constant Integer := (if Track.Is_Stage then -3 else -(6 + (P - 1) * 5));
      I : constant Natural := Track.Next (0, Back);
      S : Track.Sample renames Track.Samples (I);
      Side : constant Float :=
        (if Track.Is_Stage then 0.0 elsif P mod 2 = 1 then -2.6 else 2.6);
   begin
      X := S.X + S.RX * Side;
      Z := S.Z + S.RZ * Side;
      H := Arctan (S.TX, -S.TZ);
   end Grid_Slot;


   function Pit_Stops (I : Car_Index) return Natural is (AI (I).Stops);

   procedure Restart is
      Best_Keep : constant Float := Laps (1).Best_Time;
   begin
      Time := 0.0;
      Tick := 0;
      Race_Over := False;
      Lap_Done := False;
      New_Best := False;
      Cur_Frames := 0;
      Spec := Spec_Of (Config.Kind);
      Player_Spec := Tuned (Config.Kind, Config.Tune);
      Service_Left := 0.0;
      Service_Offer := False;
      In_Pit_Lane := False;
      Yellow_S := -1.0;
      Yellow_Until := 0.0;
      VSC_Until := 0.0;
      Stopped_T := (others => 0.0);
      Too_Fast_T := 0.0;
      Parked := 0.0;
      Laps := (others => <>);
      Laps (1).Best_Time := Best_Keep;
      Moment_Head := 0;
      Moment_Count := 0;
      Jumped := False;
      if Cur_Delta /= null then
         Cur_Delta.all := (others => 0.0);
      end if;
      case Config.Mode is
         when Race =>
            Car_Count := (if Config.Online then 2 else 1 + Config.Opponents);
            Lights := 0;
            Lights_Out := False;
         when Hotlap =>
            Car_Count := (if Config.Two_Players then 2 else 1);
            Lights_Out := True;
         when Stage =>
            Car_Count := 1;
            Lights := 0;
            Lights_Out := False;
         when Demo =>
            Car_Count := 1 + Natural'Min (Config.Opponents, 4);
            Lights_Out := True;
      end case;
      for I in 1 .. Car_Count loop
         declare
            X, Z, H : Float;
            --  In a race the player starts at the back
            Slot : constant Positive :=
              (if Config.Mode = Race then (if I = 1 then Car_Count else I - 1) else I);
         begin
            Grid_Slot (Slot, X, Z, H);
            if Config.Mode = Demo then
               declare
                  K : constant Natural := Track.Next (0, (I - 1) * Track.Count / Car_Count);
                  S : Track.Sample renames Track.Samples (K);
               begin
                  X := S.X + S.RX * S.Line_D;
                  Z := S.Z + S.RZ * S.Line_D;
                  H := Arctan (S.TX, -S.TZ);
               end;
            end if;
            Vehicle.Place (Cars (I), Config.Kind, X, Z, H);
            Laps (I).Last_S := Track.Samples (Cars (I).Hint).S;
            AI (I) := (Skill => Config.AI_Skill + Character_Of (I).Pace
                         + 0.01 * (Ada.Numerics.Float_Random.Random (Dice) - 0.5),
                       others => <>);
            AI (I).Inputs.Throttle := 0.0;
            if I = 1 and then Config.Assist.Mode = Paddles then
               Cars (I).Gear := 1;
            end if;
         end;
      end loop;
      Flag_Out := False;
      if Config.Minutes > 0 then
         --  The lap on the AI's line, a little slower
         declare
            Sum : Float := 0.0;
         begin
            for K in 0 .. Track.Count - 1 loop
               Sum := Sum + Track.Spacing / Float'Max (5.0, Track.Samples (K).Line_V);
            end loop;
            Lap_Est := Sum * 1.08;
         end;
         --  Fuel for about half of it: everyone stops once at least
         for I in 1 .. Car_Count loop
            Cars (I).Fuel := Fuel_For_Laps (Natural'Max (1, Laps_To_Go (I) / 2));
         end loop;
      else
         Cars (1).Fuel := Fuel_For_Laps (Config.Laps);
      end if;
      if Practice.Section > 0 then
         Begin_Section;
      end if;
   end Restart;

   procedure Start (S : Settings) is
   begin
      Config := S;
      --  Hot laps compare like with like: always fresh tyres and light on fuel
      if S.Mode in Hotlap | Stage then
         Config.Assist.Wear_Rate := 0.0;
         Config.Assist.Fuel_Use := False;
         Config.Minutes := 0;
      end if;
      --  An endurance race is about the stops: fuel and tyres count
      if Config.Mode = Race and then Config.Minutes > 0 then
         Config.Assist.Fuel_Use := True;
         Config.Assist.Wear_Rate := Float'Max (1.0, Config.Assist.Wear_Rate);
      end if;
      Spec := Spec_Of (S.Kind);
      Laps (1).Best_Time := 0.0;
      --  What the sky does to the ground (winter rain falls as snow)
      if S.Season = Winter and then S.Weather = Rain then
         Config.Weather := Snowing;
      end if;
      Track.Wet := (case Config.Weather is
                       when Clear | Snowing => 0.0, when Rain => 1.0, when Fog => 0.3);
      Track.Snow := (if Config.Weather = Snowing or else S.Season = Winter then 1.0 else 0.0);
      Track.Compute_Speeds
        (Mu => Spec.Mu * 0.81 * Condition_Grip (Spec)
              * (if Track.Is_Stage then Spec.Loose_Mu * 0.78 else 1.0),
         Down_Per_V2 => 0.5 * 1.2 * (Spec.Cl_F + Spec.Cl_R) / Spec.Mass,
         Power_Per_Mass => 0.9 * (case S.Kind is when Road_GT => 310_000.0,
                                                 when Race_GT3 => 410_000.0,
                                                 when Rally_4WD => 230_000.0,
                                                 when Classic_RWD => 155_000.0,
                                                 when Hyper_AWD => 510_000.0,
                                                 when Sport_Bike => 150_000.0) / Spec.Mass,
         Drag_Per_V2 => 0.5 * 1.2 * Spec.Cd_A / Spec.Mass,
         Brake_Acc => Spec.Mu * 9.81 * 0.62 * Condition_Grip (Spec)
           * (if Track.Is_Stage then Spec.Loose_Mu * 0.78 else 1.0));
      Practice := (others => <>);
      Config.Practice := (if S.Mode = Hotlap and then not S.No_Records and then not S.Two_Players
                            and then S.Practice <= Sections.Count
                          then S.Practice else 0);
      Load_Best;
      if Config.Practice > 0 then
         --  The whole lap's record and ghost have nothing to say here
         Best_Frames := 0;
         Laps (1).Best_Time := 0.0;
         Section_From := Sections.From (Config.Practice);
         Section_Len := Sections.Upto (Config.Practice) - Section_From;
         Section_Bests := Sections.Load (Sections_File);
         Practice.Section := Config.Practice;
         Practice.Of_All := Sections.Count;
         Practice.Best := Section_Bests (Config.Practice);
      end if;
      Restart;
   end Start;

   procedure Seed_Dice (Seed : Integer) is
   begin
      Ada.Numerics.Float_Random.Reset (Dice, Seed);
   end Seed_Dice;

   Fall_Time : constant := 3.0;   --  seconds on the ground after a fall

   procedure Reset_Player is
      C : Car renames Cars (1);
      --  What is broken or used stays so
      Old : constant Car := C;
      --  A stage: only back to where it has really got to
      At_I : constant Natural :=
        (if Config.Mode = Stage and then not Laps (1).On_Grid
           and then abs (Track.Samples (C.Hint).S - Laps (1).Progress) > 60.0
         then Natural (Laps (1).Progress / Track.Spacing)
         else C.Hint);
   begin
      if Config.Mode = Stage and then Laps (1).Finished then
         return;
      end if;
      if Practice.Section > 0 then
         Begin_Section;   --  at it again
         return;
      end if;
      declare
         S : Track.Sample renames Track.Samples (At_I);
      begin
         Vehicle.Place (C, Config.Kind, S.X + S.RX * S.Line_D, S.Z + S.RZ * S.Line_D,
                        Arctan (S.TX, -S.TZ));
      end;
      if Config.Assist.Mode = Paddles then
         C.Gear := 1;
      end if;
      C.Fuel := Old.Fuel;
      C.Dmg_Aero := Old.Dmg_Aero;
      C.Dmg_Engine := Old.Dmg_Engine;
      C.Toe := Old.Toe;
      for W in Wheel_Id loop
         C.Wheels (W).Wear := Old.Wheels (W).Wear;
         C.Wheels (W).Temp := Old.Wheels (W).Temp;
      end loop;
      if Config.Mode = Stage then
         Laps (1).Lap_Time := Laps (1).Lap_Time + Reset_Penalty;
         Laps (1).Resets := Laps (1).Resets + 1;
      else
         Laps (1).Invalid := True;
      end if;
   end Reset_Player;

   --  The pit box: stop in it with something to mend and the crew gets to work
   procedure Pit_Service (Hold : in out Vehicle.Inputs) is
      C : Car renames Cars (1);
      Worn : Float := 0.0;
   begin
      for W in Wheel_Id loop
         Worn := Float'Max (Worn, C.Wheels (W).Wear);
      end loop;
      if Service_Left > 0.0 then
         Hold.Throttle := 0.0;
         Hold.Brake := 1.0;
         Service_Left := Service_Left - Dt;
         if Service_Left <= 0.0 then
            Service_Left := 0.0;
            Parked := 0.0;
            C.Dmg_Aero := 0.0;
            C.Dmg_Engine := 0.0;
            C.Toe := 0.0;
            for W in Wheel_Id loop
               C.Wheels (W).Wear := 0.0;
            end loop;
            if Config.Assist.Fuel_Use then
               C.Fuel := Float'Max
                 (C.Fuel, Fuel_For_Laps (Laps_To_Go (1)));
            end if;
            AI (1).Stops := AI (1).Stops + 1;
         end if;
      elsif Tick mod 50 = 0 then
         declare
            Idx : Natural;
            T, D : Float;
            Hint : Natural := C.Hint;
            Needed : constant Float :=
              (if Config.Assist.Fuel_Use
               then Float'Max (0.0, Fuel_For_Laps (Laps_To_Go (1)) - C.Fuel)
               else 0.0);
            Broken : constant Float :=
              Float'Max (C.Dmg_Aero, Float'Max (C.Dmg_Engine, abs C.Toe / 0.07));
            Work : constant Float :=
              (if Broken > 0.01 then 20.0 * Broken else 0.0)
              + (if Worn > 0.05 then 6.0 else 0.0)
              + Needed * 0.35;
         begin
            Track.Locate (Float (C.X), Float (C.Z), Hint, Idx, T, D);
            Service_Offer := Work > 0.0 and then Track.In_Pit_Box (Idx, D);
            In_Pit_Lane := Track.In_Pit_Lane (Idx, D);
            if Service_Offer and then Speed (C) < 0.8 then
               Parked := Parked + 0.05;
               if Parked >= 1.0 then
                  Service_Left := 3.0 + Work;
               end if;
            else
               Parked := 0.0;
            end if;
         end;
      end if;
   end Pit_Service;

   --  The other machine's car: where it last said, carried on by its speed
   procedure Follow_Remote (I : Car_Index) is
      C : Car renames Cars (I);
      R : Remote_View renames Remote;
      Ahead : constant Float := Float'Min (R.Age, 0.25);
      H : constant Float := R.Heading + R.Rate * Ahead;
      FX : constant Float := Sin (R.Heading);
      FZ : constant Float := -Cos (R.Heading);
   begin
      if not R.Have then
         return;
      end if;
      --  (body axes: forward FX, FZ; to the right Cos, Sin of the heading)
      C.X := Long_Float (R.X + (R.Vx * FX + R.Vy * Cos (R.Heading)) * Ahead);
      C.Z := Long_Float (R.Z + (R.Vx * FZ + R.Vy * Sin (R.Heading)) * Ahead);
      C.Y := R.Y;
      C.Heading := H;
      C.Pitch := R.Pitch;
      C.Roll := R.Roll;
      C.Vx := R.Vx;
      C.Vy := R.Vy;
      C.Rate := R.Rate;
      C.Steer := R.Steer;
      C.Rpm := R.Rpm;
      C.Gear := Integer'Max (-1, Integer'Min (6, R.Gear));
      for W in Wheel_Id loop
         C.Wheels (W).Off_Y := Spec.Radius - 0.02;
         C.Wheels (W).Angle := C.Wheels (W).Angle + R.Vx / Spec.Radius * Dt;
      end loop;
      declare
         Idx : Natural;
         T, D : Float;
      begin
         Track.Locate (Float (C.X), Float (C.Z), C.Hint, Idx, T, D);
      end;
      Laps (I).Lap := R.Lap;
      Laps (I).Lap_Time := R.Lap_Time;
      Laps (I).S := R.S;
      Laps (I).Last_S := R.Last_S;
      Laps (I).Finished := R.Finished;
      Laps (I).Finish_Time := R.Finish_Time;
      Laps (I).On_Grid := R.On_Grid;
      --  Against the clock: it had the lead and took the flag there
      if R.Finished and then Config.Minutes > 0 then
         Flag_Out := True;
      end if;
   end Follow_Remote;

   procedure Step (Player : Vehicle.Inputs) is
      Ai_Assists : constant Assists :=
        (Abs_On => True, Tc_On => True, Mode => Automatic, Stunt => Stunt_Riders,
         Fuel_Use => Config.Minutes > 0 and then Config.Mode = Race, others => <>);
      --  (Car 1 in the menu's demo keeps its wear switches, for the tests)
      Demo_Assists : constant Assists :=
        (Abs_On => True, Tc_On => True, Mode => Automatic,
         Wear_Rate => Config.Assist.Wear_Rate, Fuel_Use => Config.Assist.Fuel_Use,
         Damage => Config.Assist.Damage, Stunt => Stunt_Riders);
      Hands : Vehicle.Inputs := Player;
   begin
      Tick := Tick + 1;
      --  Online: the lights wait for the other machine
      if not (Config.Online and then not Online_Ready) then
         Time := Time + Dt;
      end if;

      --  Start lights: one red a second, then out at a moment not quite known
      if not Lights_Out then
         declare
            Showing : constant Natural := Natural (Float'Floor (Float'Max (0.0, Time - 1.0)));
         begin
            Lights := Natural'Min (5, Showing);
            if Time > 6.3 then
               Lights_Out := True;
               Lights := 0;
            end if;
         end;
      end if;

      if Tick mod 10 = 0 then
         for I in 1 .. Car_Count loop
            if AI_Drives (I) then
               Drive_AI (I);
            end if;
         end loop;
      end if;

      for I in 1 .. Car_Count loop
         if Config.Online and then I = 2 then
            Follow_Remote (I);
         elsif AI_Drives (I) then
            if I = 1 then
               Vehicle.Step (Cars (I), Player_Spec, AI (I).Inputs, Demo_Assists);
            else
               Vehicle.Step (Cars (I), Spec, AI (I).Inputs, Ai_Assists);
            end if;
         else
            --  Past the finish: the marshals wave it down
            if Config.Mode = Stage and then Laps (1).Finished then
               Hands.Throttle := 0.0;
               Hands.Brake := Float'Max (Hands.Brake, 0.5);
            elsif (Config.Mode = Stage or else Config.Online) and then not Lights_Out then
               Hands.Brake := Float'Max (Hands.Brake, 0.2);   --  on the line, held
               Hands.Throttle := 0.0;
            end if;
            if I = 1 then
               Pit_Service (Hands);
               --  The limiter in the pit lane
               if In_Pit_Lane and then Speed (Cars (1)) > Track.Pit_Limit then
                  Hands.Throttle := 0.0;
                  if Speed (Cars (1)) > Track.Pit_Limit + 1.0 then
                     Hands.Brake := Float'Max
                       (Hands.Brake, Float'Min (0.8, (Speed (Cars (1)) - Track.Pit_Limit) * 0.15));
                  end if;
               end if;
            end if;
            if I = 1 then
               declare
                  Aids : Assists := Config.Assist;
               begin
                  Aids.Stunt := Stunt_Riders and then Force_AI;
                  Vehicle.Step (Cars (I), Player_Spec, Hands, Aids);
               end;
            else
               --  The second player: on the keys, so the gearbox shifts itself
               Vehicle.Step (Cars (I), Player_Spec, Second_Hands,
                             (Abs_On => Config.Assist.Abs_On, Tc_On => Config.Assist.Tc_On,
                              Mode => Automatic, Damage => Config.Assist.Damage, others => <>));
            end if;
         end if;
         if I = 1 and then Force_AI and then Fall_At > 0.0
           and then Laps (1).Lap_Time >= Fall_At and then Vehicle.Is_Bike (Cars (1).Kind)
         then
            Cars (1).Fallen_T := Vehicle.Dt;
            Fall_At := 0.0;
         end if;
         --  A rider down gets up after a while, back on the road
         if Cars (I).Fallen_T > Fall_Time and then I <= (if Config.Two_Players then 2 else 1) then
            if I = 1 then
               Reset_Player;
            else
               declare
                  S : Track.Sample renames Track.Samples (Cars (I).Hint);
               begin
                  Vehicle.Place (Cars (I), Config.Kind, S.X + S.RX * S.Line_D, S.Z + S.RZ * S.Line_D,
                                 Arctan (S.TX, -S.TZ));
               end;
            end if;
         end if;
         if not (Config.Online and then I = 2) then
            Update_Lap (I);
         end if;
      end loop;

      if Car_Count > 1 and then Tick mod 2 = 0 then
         for I in 1 .. Car_Count - 1 loop
            for J in I + 1 .. Car_Count loop
               Vehicle.Collide (Cars (I), Cars (J), Spec, Spec);
            end loop;
         end loop;
      end if;

      if Practice.Section > 0 then
         Update_Practice;
      end if;
      if Tick mod Moment_Every = 0 and then Config.Mode /= Demo and then not Config.Online then
         Note_Moment;
      end if;

      if Tick mod 50 = 0 then
         Watch_Race;
         Update_Order;
         if Config.Mode in Race | Stage and then Laps (1).Finished then
            Race_Over := True;
         end if;
      end if;
   end Step;

begin
   Ada.Numerics.Float_Random.Reset (Dice);
end Session;
